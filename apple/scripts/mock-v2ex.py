"""Fake V2EX for UI tests, so that no test ever posts or spends coins on the real site.

Hand-written after the site's public scripts and other clients, not captured from a signed-in page.
Received actions are written to a file. GET /reset starts over.
"""
import json, pathlib, re, struct, sys, time, zlib
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

LOG = sys.argv[1]
S = {}

def reset():
    S.update(session=S.get("session", 0) + 1, once=100, favorite=False, daily=False, nodes=["alpha", "beta"], thanked=False, unread=2, thanked_replies=[], posted=None, outside=[],
             replies=[(11, "ann", "First reply", None), (12, "bob", "I agree with this", 11), (13, "spammer", "Buy my things", None)])
    open(LOG, "w").close()
    S["failed"] = []  # Searches that have failed once

def page(signed_in, main):
    if signed_in:
        top = f'<a href="/member/me">me</a><a href="#" onclick="location.href=\'/signout?once={S["once"]}\'">Sign Out</a>'
        side = f'<img class="avatar" src="/me.png"><a href="/notifications"><strong>{S["unread"]}</strong> unread</a>'
    else:
        top, side = '<a href="/signin">Sign in</a>', ''
    return f'<html><head><meta name="viewport" content="width=device-width"></head><body><div id="Top">{top}</div><div id="Rightbar">{side}</div><div id="Main">{main}</div></body></html>'

def item(id, title, author):
    return (f'<div class="cell item"><a href="/t/{id}#reply1" class="topic-link">{title}</a><span class="topic_info">'
            f'<a class="node" href="/go/test">Test</a> <strong><a href="/member/{author}">{author}</a></strong></span></div>')

LIST = '<div id="Tabs"></div>' + item(7, "Mock topic", "ann") + item(8, "Members only", "ann") + item(9, "Spam topic", "spammer")

def search(query):
    """Stands in for sov2ex.com. "offline" never gets an answer, since the system asks again by itself; other words fail once."""
    words, start, newest = query["q"][0], int(query["from"][0]), query["sort"][0] == "created"
    if words == "nothing": return 200, {"total": 0, "hits": []}
    if words == "offline": return 0, None
    status = 429 if words == "busy" else 500 if words == "broken" or words == "halfway" and start else 200
    if status != 200 and words not in S["failed"]: S["failed"].append(words); return status, {"message": "failed"}
    if words == "slow" and not newest: time.sleep(4)
    def hit(n):
        title = f"{'New' if newest else 'Topic'} {n} about {words}"
        source = {"id": 7 if n == 0 else 300 + n, "title": title, "content": "Text", "member": "spammer" if n == 1 else "ann", "replies": n, "created": "2026-01-02T03:04:05"}
        found = {"reply_list.content": [f"A reply with <em>{words}</em> in it"]} if n % 2 else {"content": [f"Some\r\n<em>{words}</em> & more <b>"]}
        return {"_source": source, "highlight": {**found, "title": [title.replace(words, f"<em>{words}</em>")]}}
    return 200, {"total": 25, "hits": [hit(n) for n in range(start, min(start + 20, 25))]}

def compose(problem=""):
    return (f'<div class="problem"><ul><li>{problem}</li></ul></div>' if problem else '') + (
        f'<form method="post" action="/write" id="compose"><textarea name="title" id="topic_title"></textarea><textarea name="content"></textarea>'
        f'<select name="node_name"><option value="">-</option></select><input type="hidden" name="once" value="{S["once"]}"></form>')

def posted():
    title, content, node = S["posted"]
    return (f'<div class="box"><div class="header"><a href="/go/{node}">{node.title()}</a><h1>{title}</h1>'
            f'<small class="gray"><a href="/member/me">me</a></small></div><div class="topic_content"><p>{content}</p></div></div>')

def topic(id, signed_in, problem=""):
    o = S["once"]
    html = (f'<div class="box"><div class="header"><a href="/go/test">Test</a><h1>{"Mock topic" if id == 7 else "Members only"}</h1>'
            f'<small class="gray"><a href="/member/ann">ann</a></small></div><div class="topic_content"><p>Body of the topic</p></div>')
    if signed_in:
        word = "unfavorite" if S["favorite"] else "favorite"
        html += f'<div class="topic_buttons"><a href="/{word}/topic/{id}?once={o}">x</a><a onclick="location.href=\'/report/topic/{id}?once={o}\'">Report</a>'
        html += ('<span class="topic_thanked">Thanked</span>' if S["thanked"] else '') + '</div>'
    html += '</div>' + (f'<div class="problem"><ul><li>{problem}</li></ul></div>' if problem else '')
    for floor, (rid, author, text, parent) in enumerate(S["replies"], 1):
        link = f' data-parent-id="{parent}"' if parent and signed_in else ''
        thanked = '<div class="thank_area thanked"></div>' if rid in S["thanked_replies"] else ''
        html += (f'<div id="r_{rid}" class="cell"{link}><strong><a href="/member/{author}">{author}</a></strong>'
                 f'<span class="no">{floor}</span>{thanked}<div class="reply_content">{text}</div></div>')
    if signed_in:
        html += (f'<form method="post" action="/t/{id}"><textarea name="content"></textarea><input type="hidden" name="once" value="{o}">'
                 '<input type="hidden" name="reply_parent_id" value=""></form>')
    return html

TALK = [("ann", "I write down what I did every evening."), ("bob", "A recorder could do that."), ("cat", "@ann How long does it take you?"),
        ("ann", "@cat Ten minutes, and it is worth it."), ("op", "@bob\n@dan You are both right, but it has to be easy."), ("cat", "@ann #4 That sounds good, I should try it too."),
        ("dan", "@bob #2 And who listens to all of it?"), ("eve", "@ann #1 On paper or on the phone?"), ("bob", "@dan A computer, of course."), ("ann", "@eve On paper."),
        ("fay", "I only keep photos."), ("cat", "@ann #10 Paper has no search.")]

# Several people say much the same to "me", who signs in as that; for answering them together.
ASKED = [("fay", "I keep photos of everything."), ("me", "Which notebook do you use?"), ("ann", "@me A plain one with squared paper."), ("bob", "@me #2 Any with squared paper, really."),
         ("ann", "@fay Photos are nice too."), ("spammer", "Buy my things"), ("cat", "@fay @me Squared paper for me as well, and a pencil that does not smudge when it rains."), ("dan", "Following.")]

def talk(id, lines, signed_in):
    """Replies that answer each other in every way, for looking at the reply layouts."""
    S["replies"], kept = [(i, a, t.replace("\n", "<br>"), None) for i, (a, t) in enumerate(lines, id + 101)], S["replies"]
    html = topic(id, signed_in); S["replies"] = kept
    return html

CODE = '''fun labels(items: List<String>): String {
    val names = items.filter { it.isNotBlank() }.map { it.trim() }.sortedBy { it.lowercase() }.joinToString(", ")
    if (names.isEmpty()) {
        return "nothing"  // 没有内容时返回一个固定的说明，这一行注释故意写得很长，用来检查中文在代码块里的换行
    }

    return names
}'''
TOKEN = "https://example.com/files/" + "0123456789abcdef" * 8

def code_topic(signed_in):
    """Long lines, indented code and strings without spaces, in the topic and in ever narrower replies, and a wide table."""
    def block(text): return f"<pre><code>{escape(text)}</code></pre>"
    table = "<table><tr>" + "".join(f"<th>Column {i}</th>" for i in range(1, 9)) + "</tr><tr>" + "".join(f"<td>Value {i}</td>" for i in range(1, 9)) + "</tr></table>"
    texts = [("ann", "Short code:" + block("x = 1")), ("bob", "@ann #1 A long line:" + block("print(sum(number * number for number in range(1, 1000) if number % 3 == 0))")),
             ("cat", "@bob #2 No spaces:" + block(TOKEN)), ("dan", "@cat #3 Indented:" + block(CODE))]
    S["replies"], kept = [(i, a, t, None) for i, (a, t) in enumerate(texts, 401)], S["replies"]
    html = topic(300, signed_in); S["replies"] = kept
    return html.replace("<p>Body of the topic</p>", "<p>Code:</p>" + block(CODE) + block(TOKEN) + table)

FIXTURES = pathlib.Path(__file__).parents[2] / "spec/fixtures"

def long_topic(signed_in, page=1):
    """A sample topic with 100 replies, for checking that the interface stays smooth. Page 2 repeats it as later floors."""
    html = (FIXTURES / "topic-paged.html").read_text()
    if page > 1:
        html = re.sub(r'id="r_(\d+)"', r'id="r_9\1"', html)
        html = re.sub(r'class="no">(\d+)<', lambda m: f'class="no">{int(m[1]) + 100}<', html)
    return html + f'<a href="/signout?once={S["once"]}"></a>' if signed_in else html

def member(name, part):
    """ann has filled in everything; the others show nothing and hide their topics."""
    header = f'<div class="box"><div class="header"><a href="/">V2EX</a> <a href="/member/{name}">{name}</a> <strong>1</strong></div>'
    if part == "topics":
        return header + (item(7, "Mock topic", "ann") if name == "ann" else '<div class="cell"><img src="/static/img/lock256.png"></div>') + '</div>'
    if part == "replies":
        return header + ('<div class="dock_area"><span class="fade">3 days ago</span><span class="gray"><a href="/member/bob">bob</a> <a href="/go/test">Test</a> '
                         '<a href="/t/7#reply1">Mock topic</a></span></div><div class="inner"><div class="reply_content">Written by ann</div></div></div>')
    more = ('<span class="bigger">Hello there</span><span>🏢&nbsp; <strong>Mock</strong> / Tester</span>') if name == "ann" else ''
    bio = ('<div class="widgets"><a class="social_label" href="http://127.0.0.1:8378/elsewhere"><img alt="GitHub"> ann-hub</a></div>'
           '<div class="cell">I write about <b>tests</b>. <a href="https://www.v2ex.com/t/7">My topic</a></div>') if name == "ann" else ''
    return (f'<div class="box"><div class="cell"><table><tr><td><img class="avatar" src="/a.png"></td><td><h1>{name}</h1>{more}'
            f'<span class="gray">V2EX member #42, joined on 2015-06-01 10:20:30 +08:00</span></td></tr></table></div>{bio}</div>')

def long_list(page):
    """The sample home page as five different pages of a node."""
    html = (FIXTURES / "home-tab.html").read_text()
    html = re.sub(r'/t/(\d+)', lambda m: f"/t/{int(m[1]) + page * 10_000_000}", html)
    return html + '<input class="page_input" max="5">'

def all_nodes():
    """As many nodes as the site has, some with names that have their own icon."""
    known = ["python", "qna", "apple", "jobs", "programmer", "car", "openai", "macos"]
    return json.dumps([{"name": known[i] if i < len(known) else f"node{i}", "title": f"节点 {i}", "topics": 5000 - i, "aliases": [f"alias{i}"]} for i in range(1386)])

def coins(): return f'<div class="balance_area bigger">1 <img src="/static/img/silver@2x.png" alt="S"> {62 if S["daily"] else 50} <img src="/static/img/bronze@2x.png" alt="B"></div>'

def daily():
    button = "location.href = '/balance';" if S["daily"] else f"location.href = '/mission/daily/redeem?once={S['once']}';"
    done = '<div class="cell"><span class="gray"><li class="fa fa-ok-sign"></li> Collected</span></div>' if S["daily"] else ''
    return f'<div class="box">{done}<div class="cell"><input type="button" class="super normal button" value="Go" onclick="{button}"></div><div class="cell">已连续登录 {8 if S["daily"] else 7} 天</div></div>' + coins()

NODES = {"alpha": 1, "beta": 2, "test": 3}

def node(name):
    word = "unfavorite" if name in S["nodes"] else "favorite"
    return f'<div class="node-header"><a href="/{word}/node/{NODES[name]}?once={S["once"]}">x</a></div><div id="TopicsNode">' + item(7, "Mock topic", "ann").replace("cell item", "cell") + '</div>'

def my_nodes():
    return '<div id="my-nodes">' + "".join(f'<a class="grid_item" href="/go/{n}" id="n_{NODES[n]}"><img src="/a.png"><span class="fav-node-name">{n.title()}</span><span class="f12 fade">12</span></a>' for n in S["nodes"]) + '</div>'

def notice(id, words, body=""):
    payload = f'<div class="payload">{body}</div>' if body else ''
    return (f'<div class="cell" id="n_{id}"><a href="/member/ann"><img class="avatar" src="/a.png"></a><span class="fade">'
            f'<a href="/member/ann"><strong>ann</strong></a> {words} <a href="/t/7#reply1">Mock topic</a></span><span class="snow">3 days ago</span>{payload}</div>')

def signin(problem=""):
    """The real form: hashed field names, a captcha image, and a hidden, empty box for passkey errors."""
    box = f'<div class="problem">Please fix this<ul><li>{problem}</li></ul></div>' if problem else ''
    return box + '''<form method="post" action="/signin"><input type="hidden" name="next" value="/"><input type="text" name="aa1" autocapitalize="off">
<input type="hidden" name="once" value="1"><input type="password" name="bb2"><img id="captcha-image" src="/_captcha" onclick="this.src='/_captcha?now='+Date.now()">
<input type="text" name="cc3"><input type="submit" value="Sign In"></form><div id="problem" class="problem" style="display:none"></div>'''

TWO_STEP = '<form method="post" action="/2fa"><input type="text" name="code"><input type="hidden" name="once" value="1"><input type="submit" value="Go"></form>'

def png(width=280, height=80):
    """Stripes that change with every request."""
    S["images"] = S.get("images", 0) + 1
    row = bytes(255 if (x // 20 + S["images"]) % 2 else 170 for x in range(width))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress((b"\0" + row) * height)) + chunk(b"IEND", b""))

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"  # Keeps connections open like the real site

    def send(self, body, status=200, headers=(), kind="text/html"):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers: self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def redirect(self, to, headers=()): self.send("", 302, [("Location", to), *headers])
    def log(self, **entry):
        with open(LOG, "a") as f: f.write(json.dumps(entry, ensure_ascii=False) + "\n")

    @property
    def signed_in(self): return f"A2=s{S['session']}" in (self.headers.get("Cookie") or "")

    def used(self, query):
        """Checks and replaces the one-time token."""
        ok = query.get("once") == [str(S["once"])]
        S["once"] += 1
        return ok

    def do_CONNECT(self):
        """Tests make this the browser's proxy, so whatever would leave the device ends here and is only noted."""
        S["outside"].append(self.path)
        self.send("", 403)

    def do_GET(self):
        url = urlparse(self.path); path = url.path; query = parse_qs(url.query); me = self.signed_in
        if path == "/reset": reset(); S["check"] = "check" in query; S["slow"] = "slow" in query; S["guard"] = False; S["outside"] = []; return self.send("ok")
        if path == "/guard": S["guard"] = True; return self.send("ok")
        if path == "/api/search":
            self.log(path=path, q=query["q"][0], sort=query["sort"][0], start=query["from"][0], cookie=self.headers.get("Cookie"))
            status, answer = search(query)
            if not status: self.close_connection = True; return  # As if there were no network
            return self.send(json.dumps(answer), status, kind="application/json")
        if path == "/_captcha": return self.send(png(), kind="image/png")
        if path == "/signin/human": S["check"] = False; return self.redirect("/signin")
        if path == "/log": return self.send(open(LOG).read())
        if path == "/outside": return self.send("\n".join(S["outside"]))
        if path == "/elsewhere": return self.send("<h1>Another site</h1>")
        if path == "/": return self.send(page(me, LIST))
        if path == "/signin":  # Stands in for Cloudflare: something only the page itself can offer
            return self.send(page(False, '<a href="/signin/human">I am human</a>' if S["check"] else signin()))
        if path == "/2fa": return self.send(page(False, TWO_STEP))
        if path.startswith("/t/") and S.get("slow"): time.sleep(4)
        if path == "/t/7": return self.send(page(me, topic(7, me)))
        if path == "/t/200": return self.send(page(me, talk(200, TALK, me)))
        if path == "/t/201": return self.send(page(me, talk(201, ASKED, me)))
        if path == "/t/300": return self.send(page(me, code_topic(me)))
        if path == "/t/100": return self.send(long_topic(me, int(query.get("p", ["1"])[0])))
        if path == "/go/perf": return self.send(long_list(int(query["p"][0])))
        if path == "/api/nodes/list.json": return self.send(all_nodes(), kind="application/json")
        if path.startswith("/member/"):
            name, _, part = path.removeprefix("/member/").partition("/")
            return self.send(page(me, member(name, part)))
        if path.startswith("/go/") and path[4:] in NODES: return self.send(page(me, node(path[4:])))
        if path.endswith((".png", ".ico")): return self.send("", 404)  # A web view asks for pictures too
        if not me: return self.redirect("/signin")
        if path == "/my/nodes": return self.send(page(me, my_nodes()))
        if path == "/mission/daily" and "human" in query: return self.redirect(path, [("Set-Cookie", "cf_clearance=ok; Path=/")])
        if path == "/mission/daily" and S.get("guard") and "cf_clearance=ok" not in self.headers.get("Cookie", ""):  # As Cloudflare does
            return self.send('<a href="/mission/daily?human=1" style="font-size: 40px">I am human</a>', 403, [("cf-mitigated", "challenge")])
        if path == "/mission/daily": return self.send(page(me, daily()))
        if path == "/t/8": return self.send(page(me, topic(8, me)))
        if path == "/write": return self.send(page(me, compose()))
        if path == "/t/50" and S["posted"]: return self.send(page(me, posted()))
        if path == "/poll_once": return self.send(str(S["once"]))
        if path == "/my/topics": return self.send(page(me, '<div id="Tabs"></div>' + (item(7, "Mock topic", "ann") if S["favorite"] else '')))
        if path == "/notifications":
            S["unread"] = 0
            return self.send(page(me, '<div id="notifications">' + notice(1, "replied to you in", "Nice <b>work</b>") + notice(2, "thanked your topic") + '</div>'))
        if not self.used(query): return self.redirect("/")
        self.log(path=path)
        if path == "/signout": S["session"] += 1; return self.redirect("/")
        if path in ("/favorite/topic/7", "/unfavorite/topic/7"): S["favorite"] = path.startswith("/fav"); return self.redirect("/t/7")
        if path == "/mission/daily/redeem": S["daily"] = True; return self.redirect("/mission/daily")
        for name, number in NODES.items():
            if path == f"/favorite/node/{number}": S["nodes"].append(name); return self.redirect("/go/" + name)
            if path == f"/unfavorite/node/{number}": S["nodes"].remove(name); return self.redirect("/go/" + name)
        if path == "/report/topic/7": return self.redirect("/t/7")
        self.send("", 404)

    def do_POST(self):
        url = urlparse(self.path); path = url.path
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        form = parse_qs(body, keep_blank_values=True)
        cookie = [("Set-Cookie", f"A2=s{S['session']}; Path=/; HttpOnly; Max-Age=86400")]
        if path == "/signin":
            if form["cc3"] != ["abcd"]: return self.send(page(False, signin("Wrong captcha")))
            if form["bb2"] != ["right"]: return self.send(page(False, signin("Wrong password")))
            if form["aa1"] == ["twostep"]: return self.redirect("/2fa")
            return self.redirect("/", cookie)
        if path == "/2fa":
            return self.redirect("/", cookie) if form["code"] == ["123456"] else self.send(page(False, TWO_STEP))
        if not self.signed_in: return self.redirect("/signin")
        if path.startswith("/thank/"):
            ok = self.used(parse_qs(url.query))
            self.log(path=path, ok=ok)
            if ok and path.startswith("/thank/topic/"): S["thanked"] = True
            elif ok: S["thanked_replies"].append(int(path.split("/")[-1]))
            return self.send(json.dumps({"success": ok, "once": S["once"], "message": "" if ok else "Bad token"}), kind="application/json")
        if path == "/preview/markdown":
            text = (form.get("text") or form["md"])[0]
            if "too long" in text: return self.send('<span class="gray">This is too long</span>')
            bold = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
            items = "".join(f"<li>{line[2:]}</li>" for line in bold.splitlines() if line.startswith("- "))
            quote = "".join(f"<blockquote><p>{l[2:]}</p></blockquote>" for l in bold.splitlines() if l.startswith("> "))
            return self.send(quote + "<p>" + "<br>".join(l for l in bold.splitlines() if not l.startswith(("- ", "> "))) + "</p>" + (f"<ul>{items}</ul>" if items else ""))
        if path == "/write":
            ok = self.used(form); title, content, node = (form.get(k, [""])[0] for k in ("title", "content", "node_name"))
            self.log(path=path, ok=ok, title=title, content=content, node=node, syntax=form["syntax"][0])
            if not ok or not title or not node or "too soon" in title: return self.send(page(True, compose("You posted a moment ago")))
            S["posted"] = (title, content, node)
            return self.redirect("/t/50")
        if path in ("/t/7", "/t/201"):
            ok = self.used(form)
            wants_json = "json" in (self.headers.get("Accept") or "")
            text = form["content"][0]; parent = form["reply_parent_id"][0]
            self.log(path=path, ok=ok, content=text, parent=parent)
            if "too fast" in text and wants_json:
                return self.send(json.dumps({"success": False, "once": S["once"], "message": "You are replying too fast"}), kind="application/json")
            if "too fast" in text: return self.send(page(True, topic(7, True, "You are replying too fast")))
            if path == "/t/7": S["replies"].append((20 + len(S["replies"]), "me", text, int(parent) if parent else None))
            if wants_json: return self.send(json.dumps({"success": True, "reply_id": 20, "url": "/t/7#reply4"}), kind="application/json")
            return self.redirect("/t/7#reply4")
        self.send("", 404)

    def log_message(self, *args): pass

reset()
ThreadingHTTPServer(("127.0.0.1", 8378), Handler).serve_forever()
