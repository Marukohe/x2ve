# x2ve shared spec

A V2EX client with three native interfaces: `apple/` (SwiftUI), `android/` (Compose) and `harmony/` (ArkUI).
This directory holds the conventions all three follow. Change behavior here first, then in each app.

## Data sources

Reading works by parsing web pages and needs no login. Requests send `Accept-Language: zh-CN`. The user agent must not say "Android", or the site sends its mobile pages, which have other markup.

| Content | Address | Paging |
|---|---|---|
| Home tabs | `/?tab={tech,creative,play,apple,jobs,deals,city,qna,hot,all,r2}` | None |
| Node | `/go/{name}?p=N` | `input.page_input[max]`; 1 page if absent |
| Topic and replies | `/t/{id}?p=N` | Same as above, 100 floors per page |
| Member | `/member/{name}` | None |
| Member's topics, replies | `/member/{name}/topics?p=N`, `/member/{name}/replies?p=N` | Same as nodes |
| All nodes | `/api/nodes/list.json?fields=name,title,topics,aliases&sort_by=topics&reverse=1` | None |

- Take times only from the absolute time in `span[title]`; clients compute relative times (the page language can change). The one exception is a member's replies, which come with relative wording only.
- Read numbers, authors and so on by structure, not by Chinese or English wording.
- A redirect to `/signin` means login is required; a 404 or a redirect to `/` means the content does not exist or is not accessible.
- Pages are cached on disk: show the cache first, then refresh; keep cached content when offline. The official API allows 600 requests per IP per hour.

## Search

One field, behind the magnifier, finds both nodes and topics.

- Typing only filters the list of nodes, on the device. Return, or the row "Search topics for …" above the nodes, searches topics; no words are sent before that. Leading and trailing spaces are dropped, and nothing happens without words.
- Where a node is chosen for a new topic, the field finds nodes only: no such row, and Return does nothing.
- V2EX has no search of its own. sov2ex.com, an independent index, answers: `GET https://www.sov2ex.com/api/search`, never with V2EX's cookies.

| Parameter | Value |
|---|---|
| `q` | The words, percent-encoded, `+` as `%2B` |
| `sort` | `sumup` for the best match (default), `created` for the newest |
| `order` | `0`, descending |
| `operator` | `and`: all words must occur |
| `from`, `size` | Start of the page and `20`. `from + size` over 1000 is refused, so stop there |

- The answer is `{total, hits: [{_source: {id, title, content, member, replies, created}, highlight: {title, content, "postscript_list.content", "reply_list.content"}}]}`. `highlight` and each of its lists may be missing. `created` is UTC without a zone, when the topic was posted.
- Highlights are plain text, not HTML: only `<em>` and `</em>` are marks, any other `<`, `>` or `&` belongs to the text. Collapse whitespace.
- A result shows the title, up to three lines of excerpt, then author, age and number of replies. Matches have the accent color. The excerpt is the first highlight of `content`, else of `postscript_list.content`, else of `reply_list.content`, which starts with "Reply · "; without any, the start of the content. A marked title may be only a part, so mark that part inside the whole title.
- Results open as a list, like a node: in the list column of wide windows. The title is the words. Below the two orders stands "Results from sov2ex.com". Coming back from a topic does not search again.
- The next page loads at the end of the list. Leave out topics already shown. If it fails, keep the list and offer a retry there.
- Only the answer to the latest question counts, whatever order answers arrive in. Changing the order clears the list; a failed refresh keeps it.
- No results, no connection, too many requests (403, 429) and any other failure each have their own words. The last three offer a retry; nothing is repeated by itself.
- Topics by blocked users are hidden as in other lists. The service does not say who wrote a matching reply, so that excerpt cannot be filtered.

## Content blocks

HTML content is converted to blocks. Clients render only blocks and never use a WebView.

- `paragraph{spans}` `heading{level,spans}` `quote{blocks}` `list{ordered,items:[blocks]}`
- `code{text}` `image{url,link?}` `table{rows:[[spans]]}` `divider`
- `span{text, bold?, italic?, code?, strike?, link?}`; omit fields that are false or empty
- Collapse whitespace by HTML rules; `<br>` becomes `\n`; code blocks keep their original whitespace
- Code blocks wrap long lines to the available width, also inside nested replies, and break a string without spaces anywhere. They never scroll sideways or widen the page. Line breaks, indentation, the fixed-width font and text selection stay. Tables do scroll sideways.
- Images inside paragraphs become separate blocks; link and image addresses are made absolute; an `iframe` becomes a link paragraph
- A text selection can span adjacent paragraphs, headings, lists and quotes

## Reply relations

Each reply has at most one parent. Pages served to signed-in users may name it (`data-parent-id`, or a link to `#r_{id}` in the quote above the reply); that always wins. Otherwise, take the first `@username` in the content and look only at earlier floors:
1. With `#N`, if floor N really is by that user → floor N
2. Otherwise → that user's most recent earlier floor
3. Not found → no parent

Content that starts by naming several members (`@ann @bob …`, also on separate lines) answers the topic and has no parent, since no one reply stands for that. The site's own editor does the same. Names further into the text do not count.

The settings offer the same seven layouts as the site's. The choice is kept on the device and changes open topics at once. The tree was the default up to 0.2.0: an installation that already has data and no saved choice keeps the tree. Every reply shows its own floor number.

| Layout | Order | Shows the parent by |
|---|---|---|
| Flat | Floor | Nothing |
| Quoted line | Floor | One line of the parent above the text |
| Links with preview | Floor | A small `↩ #N` and, below the parent, links to its answers. Tapping one shows that reply in place |
| Nested box (default) | Threads | One box with all answers below the first comment; `→ #N` if the parent is not the first comment |
| Tree | Threads | Indentation, at most five levels; `→ #N` below that |
| Conversation lines | Floor | A colored line beside the avatars; `→ #N` if the reply above on that line is not the parent |
| Quoted replies | Floor | The parents quoted inside each other, at most three |

- Threads: replies without a parent are first comments, ordered by floor. Direct and indirect replies follow in tree preorder, with siblings ordered by floor.
- Tree: tapping the line below an avatar folds the answers away and leaves their number to tap.
- Lines: at most five lanes and six colors. A conversation keeps the lane nearest the avatars that was free at its first reply. When all are taken, the one whose next reply is farthest away pauses, drawn as dots. A reply that nobody answers and that answers nobody gets no line.
- Tapping `→ #N` or a quote opens the whole conversation.
- Each page is arranged by itself. A reply whose parent is on an earlier page stays on its page as a first comment and shows a one-line quote with the floor number, so nothing is inserted where the user has already read.
- When showing only the original poster, list replies flat by floor and quote every parent.

Conversation = the chain of parents back to the origin, plus direct replies to the current floor.

## Account

- Sign in with a native form in front of V2EX's own page, which runs in a web view that keeps no session: delete its cookies, except Cloudflare's, before and after signing in. Show the page's captcha image, put the user's input into the page's form and submit that. Show the page itself whenever it holds no known form (human check) or the user prefers it.
- Do not make the user wait: show the form at once, load the page ahead of time (when the sidebar opens), use it as soon as its markup is there, and take the cookies as soon as it leaves the sign-in steps.
- Open `https://edge.v2ex.com/signin`, where `www.v2ex.com/signin` redirects to.
- Send the password only to V2EX, and never store or log it.
- When the page leaves `/signin`, `/2fa` and `/forgot`, copy its cookies to the app.
- Cloudflare may show a human check before the sign-in page. Leave it to the user. If any other request gets one (`cf-mitigated: challenge`), say so; never try to get around it.
- The page of the daily reward is often guarded like this. When the user asks for the reward and gets a check, show `/mission/daily` itself in the web view used for signing in, with the session's cookies while it is open. Once they have passed, follow the page's button for them, once; then read the result, close the page and delete the cookies again. If the button's token was too old, the site leads home: go back to the page and leave its button to the user.
- A page is signed in if it contains `/signout`. The session may belong to `www` or `edge.v2ex.com`; try both and keep the one that works.
- Actions take a one-time token. Get it from `/poll_once` or from the page right before acting:

| Action | Request |
|---|---|
| Thank | POST `/thank/topic/{id}?once=` or `/thank/reply/{id}?once=`, answers JSON `{success, message}` |
| Favorite, report | GET the address found on the topic page: `/favorite`, `/unfavorite` or `/report` + `/topic/{id}?once=` |
| Favorite node | GET the address found on the node page: `/favorite` or `/unfavorite` + `/node/{number}?once=` |
| Daily reward | GET `/mission/daily/redeem?once=` as found on `/mission/daily`; without it, today's was already collected |
| Reply | POST `/t/{id}` with every field of the page's form; set `reply_parent_id` if it exists, otherwise start with `@name #floor`. For several people see below |
| New topic | POST `/write` with every field of the form on `/write?node={name}`, plus `title`, `content`, `node_name`, `syntax=markdown` and `once`; ends on `/t/{id}` |

- Ask for JSON when posting a reply (`Accept: application/json`, `X-Requested-With: XMLHttpRequest`), as the site's own page does. The answer is `{success, message}`.
- V2EX renders every reply as Markdown. Offer buttons for the common marks, continue lists on Enter, and turn smart quotes and dashes off. After `@name`, put a blank line before text that starts with a list, quote, heading or code block.
- One reply can answer several people. While a reply is being answered, a button beside its name opens a list to add and remove people:
  - It lists the authors of the loaded replies, each once, without the user and blocked people. Show the latest of their replies that answers or mentions the user, otherwise their latest. Those who turned to the user come first, then everyone else, both by floor. The user is not listed even when answering their own reply: choosing somebody takes their place.
  - A choice counts at once, however the list is closed. The last person cannot be taken away. Afterwards the keyboard comes back.
  - With two or more, start the text with `@ann @bob `, in the order they were chosen and never with floors, and leave `reply_parent_id` empty: the site shows such a reply on its own, below nobody. The rule about the blank line above holds here too. The bar then says how many people and who.
  - Blocking somebody who was chosen takes them away at once if anybody else is left. They must not be answered without being in the list.
  - With one left, everything is as if only they had been chosen; the person first answered keeps the reply they were answered for.
  - An empty field with several people stays open when the keyboard hides. The draft belongs to the reply first answered. Closing the bar or sending forgets the people; a failed attempt keeps the text and the people.
  - The preview shows exactly what would be sent.
- Writing `@` in a reply offers the people of the topic, whether it answers the topic or a floor:
  - It works while the cursor follows an `@` with nothing or a part of a name (`A-Z a-z 0-9 _ - .`) in between, and nothing is selected. An `@` right after an English letter, a digit or `_` does not count, as in an email address. After the start of a line, a space, punctuation or Chinese it does.
  - Offer the author of the topic and everyone who replied, each once, from what is loaded: whoever replied last first, an author without replies last. Leave out the user, blocked people and whoever is being answered already. No requests.
  - The part of a name filters without regard to case. Names that start with it come before those that contain it; otherwise the order stays. Without a match nothing is shown.
  - Picking replaces the text from the `@` to the cursor with `@name ` and leaves the cursor behind it; a space that already follows is not doubled, and everything else after the cursor stays. The keyboard stays, undo brings the typed part back, and the next `@` offers people again.
  - It is only text. The people being answered, `reply_parent_id`, drafts and the preview do not change, and a name nobody picked is sent as written.
  - Never disturb an input method. While Pinyin is composing, its letters filter too, without the spaces or apostrophes it puts between syllables; picking ends the composition first, so that no letter is lost or written twice.
  - A phone shows one row of avatars and names to swipe through, right above the bar; wide windows a list of about six rows. The background is opaque. Hide it when the field loses the focus, on sending and in the preview.
  - With a real keyboard ↑ and ↓ move, Return or Tab picks, and Esc hides the people until the next `@` without closing the bar. While composing or with nobody shown, these keys keep their meaning. ⌘ Return always sends.
- Preview with POST `/preview/markdown` and `text`, `reply=1`, `topic_content=1`: the same renderer, answering with HTML. A single `span.gray` is a refusal, not a preview.
- A new topic is posted once the request ends on `/t/{id}`, even if that page does not load. Otherwise show the page's `.problem`; without one, say that it may have gone through.
- A title is required and has up to 120 characters, the content is optional and has up to 20000, both counted in UTF-16 units.
- Preview a topic with POST `/preview/markdown` and `md`, `topic_content=1`.
- The button for a new topic is at the top of every topic list except the favorites and search results. On a node's page the node is already chosen. The draft (title, content, node) stays on the device until the topic is posted. Afterwards, open the new topic.
- While reading, only a round button at the bottom right offers to reply; thanking and favorites are in the menu at the top. The field opens on the topic screen, on top of the keyboard. Opening it must not redraw the topic.
- Choosing to answer a reply always ends with the keyboard up. The closing sheet can take the focus back, so check once it is gone and focus again.
- Hide the keyboard before another screen covers the topic. On return, keep the draft and the reply being answered, but leave the keyboard down.
- While writing, a tap anywhere on the topic hides the keyboard and does nothing else; there is also a button for it. An empty field closes, a draft stays.
- A topic page opens with the title, author and node the list already showed, and only the text below is a placeholder until it loads.
- Never repeat an action automatically. If the connection breaks after sending, say that it may have gone through.
- Always confirm before thanking: it spends coins and cannot be undone.
- The nodes in the sidebar are the user's favorite nodes (`/my/nodes`). Read them after signing in, when the favorites open, and when the sidebar opens if the last time was over ten minutes ago. Changing them in the app changes them on the site; undo it here if that fails, and say why.
- Nodes pinned before signing in stay and are marked as being only on this device. Never add them to the account without being asked. A node that was a favorite and no longer is one goes away.
- The favorites page has two parts, topics and nodes.
- The account sheet shows the coins (`.balance_area`, on every signed-in page) and offers the daily reward. Collect it only when the user taps it, then show how many coins came in.
- Sharing a topic is a button at the top of its page. Send its title along with the address.
- Blocking is local and works signed out. It hides a user's topics, replies and notifications.
- There is no known way to report a single reply.
- Signed-in markup comes from the site's public scripts and other open-source clients. No signed-in page has been captured yet, so treat it as unconfirmed.

## Member page

- Avatars, author names, mentions and any other `/member/{name}` link open the member page inside the app. In topic lists, the avatar opens the member and the rest of the row the topic.
- Show the avatar already on screen at once, then the cached page, then the fresh one.
- Header: avatar, name, member number and join date, then tagline, work, bio and links, each only if filled in. Below it, topics and replies.
- Members can hide their topics (a lock image and no list). Say so; it is not an error, so offer no retry.
- A blocked member's page keeps its header and offers to unblock instead of showing lists.

## Interface

- Grey-white background, one accent color, no heavy shadows; layers are separated by brightness. Colors are in `tokens.json`.
- Wide windows show three columns: sidebar, list and detail. With less room the sidebar slides over the other two. Dragging the edge of the sidebar resizes it, and double-tapping the edge shrinks it to icons; nothing is drawn there. It can be grabbed up to 24 points to either side, ahead of scrolling, so that a finger finds it. The edge follows the finger all the way and settles on a size when let go; the pages beside it only move meanwhile, and lay out their text once at the end. The size is remembered. The open topic is marked in the list, text is at most 740 points wide, actions open in a popover beside the button that was tapped, and other bottom sheets become a small card in the middle. A narrow window, such as in split view, gets the phone layout. A Mac draws text and controls smaller, since a pointer needs no finger-sized targets, highlights what is under the pointer, and keeps its toolbar buttons free of the accent color. It has a refresh button, since a mouse cannot pull, and opens web links in the browser.
- The sidebar is a single-line list. The first screen shows only what is needed; the rest goes into bottom sheets.
- No system dropdown menus. Sheets have a round close button at the top left and a centered title.
- The Mac app checks for updates once a day and on request, offers each version once, and never installs one without being asked.
- Icons use one consistent thin-line style. Do not mix languages within one interface.
- The interface comes in Simplified Chinese, Traditional Chinese and English. It follows the system by default and falls back to English for unsupported system languages. Switching in settings takes effect at once.
- Only the interface is translated. Topics, replies and node names are shown as written on V2EX.
- Titles of topics already read are dimmed.
- Body text is 17 with generous line spacing; metadata is 13 in secondary grey only.

## Test samples

`fixtures/*.html` follow the markup of V2EX pages, with invented names and content, and `fixtures/*.expected.json` are the parsed results. Every platform's parser must produce the same JSON.
Review differences by hand before changing the expected files.
