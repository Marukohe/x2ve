# x2ve shared spec

A V2EX client with three native interfaces: `apple/` (SwiftUI), `android/` (Compose) and `harmony/` (ArkUI).
This directory holds the conventions all three follow. Change behavior here first, then in each app.

## Data sources

Reading works by parsing web pages and needs no login. Requests send `Accept-Language: zh-CN`.

| Content | Address | Paging |
|---|---|---|
| Home tabs | `/?tab={tech,creative,play,apple,jobs,deals,city,qna,hot,all,r2}` | None |
| Node | `/go/{name}?p=N` | `input.page_input[max]`; 1 page if absent |
| Topic and replies | `/t/{id}?p=N` | Same as above, 100 floors per page |
| All nodes | `/api/nodes/list.json?fields=name,title,topics,aliases&sort_by=topics&reverse=1` | None |

- Take times only from the absolute time in `span[title]`; clients compute relative times (the page language can change).
- Read numbers, authors and so on by structure, not by Chinese or English wording.
- A redirect to `/signin` means login is required; a 404 or a redirect to `/` means the content does not exist or is not accessible.
- Pages are cached on disk: show the cache first, then refresh; keep cached content when offline. The official API allows 600 requests per IP per hour.

## Content blocks

HTML content is converted to blocks. Clients render only blocks and never use a WebView.

- `paragraph{spans}` `heading{level,spans}` `quote{blocks}` `list{ordered,items:[blocks]}`
- `code{text}` `image{url,link?}` `table{rows:[[spans]]}` `divider`
- `span{text, bold?, italic?, code?, strike?, link?}`; omit fields that are false or empty
- Collapse whitespace by HTML rules; `<br>` becomes `\n`; code blocks keep their original whitespace
- Images inside paragraphs become separate blocks; link and image addresses are made absolute; an `iframe` becomes a link paragraph
- A text selection can span adjacent paragraphs, headings, lists and quotes

## Reply relations

Each reply has at most one parent. Take the first `@username` in the content and look only at earlier floors:
1. With `#N`, if floor N really is by that user → floor N
2. Otherwise → that user's most recent earlier floor
3. Not found → no parent

The list is arranged in threads. Replies without a parent are first comments, ordered by floor. Direct and indirect replies follow in tree preorder, with siblings ordered by floor.
- Indent only one level regardless of depth, joined to the first comment by a line. Every reply shows its own floor number.
- If the parent is in the thread but is not the first comment, show `→ #N`; tapping it opens the whole conversation.
- Each page forms its own threads. A reply whose parent is on an earlier page stays on its page as a first comment and shows a one-line quote with the floor number, so nothing is inserted where the user has already read.
- When showing only the original poster, list replies flat by floor and quote every parent.

Conversation = the chain of parents back to the origin, plus direct replies to the current floor.

## Interface

- Grey-white background, one accent color, no heavy shadows; layers are separated by brightness. Colors are in `tokens.json`.
- The sidebar is a single-line list. The first screen shows only what is needed; the rest goes into bottom sheets.
- No system dropdown menus. Sheets have a round close button at the top left and a centered title.
- Icons use one consistent thin-line style. Do not mix languages within one interface.
- The interface comes in Simplified Chinese, Traditional Chinese and English. It follows the system by default and falls back to English for unsupported system languages. Switching in settings takes effect at once.
- Only the interface is translated. Topics, replies and node names are shown as written on V2EX.
- Titles of topics already read are dimmed.
- Body text is 17 with generous line spacing; metadata is 13 in secondary grey only.

## Test samples

`fixtures/*.html` follow the markup of V2EX pages, with invented names and content, and `fixtures/*.expected.json` are the parsed results. Every platform's parser must produce the same JSON.
Review differences by hand before changing the expected files.
