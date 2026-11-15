---
name: jira_attachments
description: Use when you need to read a Jira ticket's full content (summary, description, reproduction steps, firmware/APP versions, 问题时间, comments) and download all its attachments (log zips, images, videos, files) to a local per-issue directory — given a Jira URL or issue key from jira-phone.mioffice.cn or jira.n.xiaomi.com. Triggered by "下载 Jira 附件" / "读 Jira 单" / "拉 Jira 日志" / a jira-phone.mioffice.cn or jira.n.xiaomi.com URL needing full issue info.
---

# Jira Attachments & Issue Info

Read a Jira ticket's full information and download all its attachments (logs, zips, images, videos) to a clean local per-issue directory. Primary path: Jira MCP (`jira_download_attachments`). Fallback when MCP download is broken (session expired / 302 / no download tool / partial): **drive Safari** — Safari holds the live CAS-SSO session, so it fetches every attachment directly, byte-exact, to the per-issue dir. No curl, no bundled cookies, no Charles capture. Solves the real traps: **which MCP server** (two Jira hosts, different tool prefixes), **where MCP bytes actually land** (`jira_download_attachments` returns a summary; bytes land as blobs in the tool-results cache — not in the result, not base64, not CAS HTML), and **the Safari fallback** (drive Safari to blob-download each attachment via its `url` field, then move/verify/extract).

## When to Use
- Given a Jira URL or issue key, need the ticket's full content + attachments locally.
- Need to download Jira log zips / images / videos for analysis.
- Another skill/agent needs Jira issue context fed into it.

**When NOT to use:** you only need to *write* a comment or transition status (use the Jira MCP tools directly). This skill is for *reading* issue info + *downloading* attachments.

## Inputs (from caller)

**Per-issue download directory (`<ISSUE_DIR>`)** — provided by the caller (e.g. the `jira-fix-single` agent) as the location to download + extract all attachments for this issue. The skill **receives** this directory and uses it for every download / extract / verify step below; it does **not** pick its own location when a caller path is given. **If no download directory is received** (standalone invocation with no caller path — e.g. a direct "下载 Jira 附件" trigger not coming from an agent), the skill defaults `<ISSUE_DIR>` to `~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/` — **与 `jira-fix-single` agent 的附件存储目录完全一致**（agent 生成并传入的也是 `~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/`），确保「agent 存、skill 取」永远落在同一目录，不脱节。one per-issue `<ISSUE_KEY>` subdir (never flat, to honor the one-dir-per-issue rule in 3.1).

**缺必填 → STOP**：`<ISSUE_DIR>` 缺失时回退默认（不 STOP）；但 **issue key/URL 缺失 → STOP 报 caller**——无 issue key 无法读单/下载附件，不得臆造 key。

## Step 0 — Enable AllowJavaScriptFromAppleEvents（首要任务, 第一步）
**进入本 skill 第一件事**（在 Step 1 读单/选 MCP server 之前）：自己开启 Safari 的 Allow JavaScript from Apple Events——不请 caller、不等 Step 4 fallback 才发现 pref 关着。

```bash
defaults write com.apple.Safari AllowJavaScriptFromAppleEvents -bool true
```

- pref 默认 off/absent；**不开则 Step 4 Safari fallback（MCP 下载失败时唯一兜底）起不来**，且 dispatch 本 skill 的 agent（jira-fix-single）后续的 `log_decryption`（取 AES key）、`mail_attachment`（取 dSYM）也都依赖它。
- 本 skill 与 dispatch 它的 agent **都自己跑该 `defaults write`，不请 caller 中途开启**。auto mode 下由 settings.json permission 放行（见下「auto mode 拒绝处理」）。
- **auto mode 拒绝处理**：若 `defaults write` 被 auto classifier 拒（持久偏好默认拒），STOP 并报 caller：需在 `~/.claude/settings.json` 加 `Bash(defaults write com.apple.Safari AllowJavaScriptFromAppleEvents:*)` + `Bash(defaults delete com.apple.Safari AllowJavaScriptFromAppleEvents:*)` 两条 allow permission 后重试。**不得谎称已开启、不得跳过本步直接下载**。
- 任务结束（无论 Step 3 MCP 成功还是 Step 4 Safari fallback）按 Step 5 `defaults delete com.apple.Safari AllowJavaScriptFromAppleEvents` 还原默认 off。

## Step 1 — Parse issue key + pick MCP server by host

The Jira host decides the MCP server (different tool prefixes).

| Jira host | MCP server | prefix | attachment download? |
|---|---|---|---|
| `jira-phone.mioffice.cn` | JiraMCP | `mcp__JiraMCP__` | ✅ `jira_download_attachments`, `jira_get_issue_images` |
| `jira.n.xiaomi.com` | old-mi-jira | `mcp__old-mi-jira__` | ❌ no attachment download (read-only `jira_issue_get_tool`) |

- Extract the issue key from the URL (e.g. `<ISSUE_KEY>`).
- If the chosen server returns 302/redirect, fall back to the other server.
- Use the SAME server for all reads in one task.

## Step 2 — Read full issue info

```
mcp__JiraMCP__jira_get_issue(issue_key=<KEY>, fields="*all", comment_limit=10)
```
Capture: summary, description, steps, 预期结果/实际结果, 固件/APP 版本, **问题时间** (the timestamp the bug occurred), status, assignee/reporter, labels, components, comments.

For `jira.n.xiaomi.com`: `mcp__old-mi-jira__jira_issue_get_tool(issue_key=<KEY>)`.

**Extract non-Jira file links from description + comments:** The Jira attachment list (Step 3.2) only contains files uploaded to Jira. Description and comments may reference external file links — feishu cloud-drive files (`mi.feishu.cn/file/...`, `mi-p.feishu.cn/file/...`), feishu docs/wiki, etc. These are NOT Jira attachments and this skill does NOT download them (the `feishu` skill owns feishu resources). After reading, scan description + comments for `feishu.cn/file/` / `feishu.cn/docx/` / `feishu.cn/wiki/` URLs and **list them to the caller explicitly, separate from the Jira attachment list**, so the caller can hand them to the `feishu` skill or download manually. Failing to surface these leaves "linked files" silently missing from the per-issue dir — a common cause of incomplete downloads.

## Step 3 — Download attachments (primary: MCP for jira-phone)

### 3.0 AllowJavaScriptFromAppleEvents 已在 Step 0 开启
Step 0（首要任务）已 `defaults write` 开启 pref，本步无需再开。若跳过 Step 0 直入 Step 3（如独立调本 skill 从 Step 3 入口），补开 `defaults write com.apple.Safari AllowJavaScriptFromAppleEvents -bool true`（auto mode 拒绝处理见 Step 0）。

### 3.1 Attachment directory rule (mandatory)
All attachments download/extract to **one dir per issue** = `<ISSUE_DIR>` (the caller-provided download directory; defaults to `~/Downloads/jira-bugfix-flow/<ISSUE_KEY>/` when no caller path is given — 与 `jira-fix-single` agent 一致). Never use `~/Downloads/` root, `/tmp`, the tool-results cache dir, or project dir. Final dir holds only attachment files + extracted products — no blob/CAS-HTML leftovers.

### 3.2 Get attachment manifest
```
mcp__JiraMCP__jira_get_issue(issue_key=<KEY>, fields="attachment")
```
Record each attachment's `filename` + `size` (bytes) + `content_type` **and the `url` field** — `url` is the per-attachment download address `https://<host>/secure/attachment/<id>/<filename>`; the Safari fallback (Step 4) downloads via this `url`, so capture it here.

### 3.3 Call the download tool
```
mkdir -p <ISSUE_DIR>
mcp__JiraMCP__jira_download_attachments(issue_key=<KEY>)
```
**Critical knowledge — do not misread the result:** the tool returns a *summary* `{"success":true,"downloaded":N,"failed":[]}` — **NOT base64, NOT file contents, NOT CAS HTML**. The real bytes land as an embedded resource that Claude Code auto-saves to the current session's tool-results cache dir, as files named `mcp-JiraMCP-blob-<ts>-<rand>.{zip,bin,mp4,txt,...}`.

**Do NOT use anonymous `curl`/PAT direct to a Jira host** — a CAS gateway sits in front and 302-redirects every unauthenticated request to `cas.mioffice.cn/login`. The returned ~4 KB HTML is the CAS login page, not a download result. When `jira_download_attachments` is broken, use the **Safari fallback (Step 4)**, which rides Safari's live CAS session — not curl.

**If `jira_download_attachments` returns `session expired` / 302 / error:** do NOT treat as a hard stop and do NOT retry blindly. The read API (`jira_get_issue`) and the download API share the MCP session but can fall out of sync — read often stays alive after download expires. Immediately go to Step 4 (Safari fallback); get the manifest there via `jira_get_issue(fields="attachment")` (Step 4.0) — read is usually still valid. Do NOT report "all downloads failed" without trying Safari.

### 3.4 Archive blobs from tool-results (transparent to the user)
Match each attachment to its blob by exact byte `size`, then `mv` + rename to the original filename:
```bash
# locate current session's tool-results dir (most recently modified)
TR=$(find ~/.claude/projects -maxdepth 3 -type d -name tool-results \
     -exec stat -f '%m %N' {} \; | sort -rn | head -1 | cut -d' ' -f2-)
# for each attachment (filename, size):
#   blob=$(find "$TR" -maxdepth 1 -type f -name 'mcp-JiraMCP-blob-*' -size ${SIZE}c | head -1)
#   mv "$blob" <ISSUE_DIR>/<FILENAME>
```

### 3.5 Extract + clean up
- `.zip` → `unzip -o <ISSUE_DIR>/<zip> -d <ISSUE_DIR>/` → read extracted `.log` text. **Never base64-decode; never read zip/blob bytes as log text.**
- Image attachments → `mcp__JiraMCP__jira_get_issue_images(issue_key=<KEY>)` (saved into the same dir).
- Clean cache: `find "$TR" -maxdepth 1 -name 'mcp-JiraMCP-blob-*' -delete`.

### 3.6 Verify
`ls -la <ISSUE_DIR>/` — each file's size must match the Jira metadata. If no size-matched blob was found for an attachment, report THAT attachment as missing (MCP download failed → go to Step 4) — do not silently skip, do not fabricate logs, do not read zip bytes as `.log`.

### jira.n.xiaomi.com (old-mi-jira)
No `jira_download_attachments` — there is no MCP download tool for this host, so **always** use the **Step 4 Safari fallback** to get attachments (works as long as Safari is logged into `jira.n.xiaomi.com`). Read issue info via `jira_issue_get_tool` when its session is alive; it returns 302 (`connected:false`) when expired — in that case get the manifest via Safari `do JavaScript` fetch of `https://jira.n.xiaomi.com/rest/api/2/issue/<KEY>?fields=attachment` (same-origin, session cookies). Do NOT tell the user attachments "must be placed manually".

## Step 4 — Safari fallback (when `jira_download_attachments` fails)

**Rule: as long as `jira_download_attachments` fails to download, drive Safari to fetch every attachment.** Safari holds the live CAS-SSO session, so it downloads where curl/MCP can't. No bundled cookies, no Charles `.chlz`, no param refresh.

Triggers:
- `mcp__JiraMCP__jira_download_attachments` errors / "session expired" / 302 / "not found" / `failed` non-empty / a size-matched blob is missing (partial failure);
- host is `jira.n.xiaomi.com` (old-mi-jira has **no** download tool — go straight to Safari);
- image/video attachments must be saved as real files (MCP `jira_get_issue_images` returns inline vision content, not a file).

If `jira_download_attachments` succeeds and every attachment is on disk with matching size, **skip Step 4**.

**Prereq:** Safari logged into the target host (CAS SSO complete). If a Safari navigation yields no file (CAS-redirect), tell the user to open `https://<host>/browse/<KEY>` in Safari and complete login first.

### 4.0 Get the manifest (filename + size + content_type + `url`)
Get it via MCP read (read works even when download is broken):
```
mcp__JiraMCP__jira_get_issue(issue_key=<KEY>, fields="attachment")   # jira-phone
mcp__old-mi-jira__jira_issue_get_tool(issue_key=<KEY>)                 # jira.n.xiaomi.com (if alive)
```
If MCP read is also dead (e.g. old-mi-jira 302), get the manifest via the Step 4.2 `do JavaScript` pattern, fetching `https://<host>/rest/api/2/issue/<KEY>?fields=attachment` and `JSON.stringify`-ing the result.

For each attachment record: `filename`, `size` (bytes), `content_type`, `url`.

### 4.1 Pick the download method
Safari downloads binary types on navigation, but **previews inline** for video/audio (no file saved). Two methods:

- **`do JavaScript` blob fetch (4.2)** — uniform, works for ALL types incl. video. Fetches the `url` as a blob (session cookies via `credentials:'include'`, same-origin) and triggers a download with the original filename → byte-exact, no inline preview. **Recommended for every attachment.**
- **Navigation `open location <url>`** — simpler, no JS — but only downloads binary types (zip/tar.gz/log/pdf/images). ⚠ Safari's "Open safe files after downloading" may auto-unzip `.zip` and move the original to `~/.Trash` (recover by byte size, 4.3); video/audio preview inline (use 4.2 instead).

### 4.2 do-JS blob download (the verified uniform method)
Requires Safari's "Allow JavaScript from Apple Events". Enable it, then restore after (the pref is **off/absent by default**). Open **one** new tab — if Safari is already open, **add a tab to the existing window** (leave the user's tabs untouched); if Safari has no window, make one. Drive all downloads inside that one tab, then close it in 4.4.

Build `ITEMS_JSON` = a JSON array of `{"u": <url-field>, "f": <filename>}` per attachment from the manifest (4.0). Then one `do JavaScript` blob-fetches every attachment sequentially (2 s stagger so the browser saves each):
```bash
# enable (record current first if you want to restore to a non-default value)
defaults write com.apple.Safari AllowJavaScriptFromAppleEvents -bool true
# ITEMS_JSON e.g.: [{"u":"https://<HOST>/secure/attachment/<id>/<filename>","f":"<filename>"}, ...]
# use the `url` field, NOT /rest/api/2/attachment/content/<id> (404s)
osascript <<'OASCRIPT'
tell application "Safari"
  activate
  if (count of windows) = 0 then
    make new document
    set theTab to tab 1 of window 1
  else
    tell window 1
      set theTab to make new tab
    end tell
  end if
  set URL of theTab to "https://<HOST>/browse/<KEY>"
  delay 6
  do JavaScript "var items=<ITEMS_JSON>;(function next(i){if(i>=items.length)return;fetch(items[i].u,{credentials:'include'}).then(function(r){return r.blob();}).then(function(b){var a=document.createElement('a');a.href=URL.createObjectURL(b);a.download=items[i].f;document.body.appendChild(a);a.click();setTimeout(function(){next(i+1);},2000);});})(0);0" in theTab
end tell
OASCRIPT
# after 4.3 has confirmed all files landed:
defaults delete com.apple.Safari AllowJavaScriptFromAppleEvents 2>/dev/null
```
- One tab, one `do JavaScript`; keep the tab open while 4.3 polls, then close it in 4.4.
- The fetch is **same-origin** (the tab is on `<host>`), `credentials:'include'` sends the CAS/Jira session cookies, the server serves the real bytes (the same GET the browser does to preview/download), and the blob+`anchor.click()` forces a save with the chosen filename to `~/Downloads/`.

⚠ **Use the `url` field** (`/secure/attachment/<id>/<filename>`), **NOT** `/rest/api/2/attachment/content/<id>` — the content endpoint returns `HTTP 404` (an XML `<status><status-code>404</status-code>…</status>` body, ~139 B) for some attachments. The `url` field always serves the bytes.

### 4.3 Poll + collect into the per-issue dir
Safari saves to `~/Downloads/`. Poll for each file by **exact byte size** (handles Safari renaming and confirms completeness — a partial download won't match):

**MUST use the poll loop below, NOT a fixed `osascript delay`.** A fixed `delay 25` / `delay 30` is a common mistake — do-JS blob fetch on large files (10MB+ video) can take >45s to land (fetch reads the whole blob into memory, then `anchor.click()` triggers the save); a fixed delay shorter than the actual download time misses the file, falsely reports failure, and triggers wasteful re-downloads. The 90-iteration × 2s poll loop adapts to any download time — always use it.
```bash
DEST=<ISSUE_DIR>
# for each expected (filename, size):
for i in $(seq 1 90); do
  f=$(find ~/Downloads ~/.Trash -maxdepth 2 -type f -size <SIZE>c 2>/dev/null | head -1)
  [ -n "$f" ] && { mv "$f" "$DEST/<FILENAME>"; break; }
  sleep 2
done
```
- `.zip` auto-unzipped by Safari → original moved to `~/.Trash`; the poll checks `~/.Trash` too. Remove the auto-extract folder Safari leaves in `~/Downloads` (`rm -rf ~/Downloads/<zip-basename-without-.zip>`).
- Verify each file: `wc -c "$DEST/<FILENAME>"` == manifest `size`. A ~139-B file ⇒ you hit the content-endpoint 404 — re-download that one via its `url` field (4.2).

### 4.4 Extract + close the tab you added
- `unzip -o` zips (incl. nested) into `<ISSUE_DIR>`; never read zip bytes as `.log`.
- Close **the one tab you added in 4.2** (matched by URL containing `browse/<KEY>`) — leave the user's other tabs/windows untouched:
```bash
osascript -e 'tell application "Safari"
  set toClose to {}
  repeat with w in windows
    repeat with t in tabs of w
      try
        set u to URL of t
        if u contains "browse/<KEY>" then set end of toClose to t
      end try
    end repeat
  end repeat
  repeat with t in toClose
    try
      close t
    end try
  end repeat
end tell'
```

## Step 5 — Restore Safari pref
After all downloads/extracts are done (Step 3 MCP success OR Step 4 Safari fallback complete), restore the Safari pref to its default off state:
```bash
defaults delete com.apple.Safari AllowJavaScriptFromAppleEvents 2>/dev/null
```
Idempotent with the Step 4.2 restore — both use `2>/dev/null`, so running both on the fallback path is safe.

## Output to caller
Return a structured summary with **all obtained info** — issue key + host + 以下字段(从 issue fields + description + comments 提取,缺的标「未记录」,不臆造):

- **问题描述**:description 原文(summary + description 全量)
- **问题发生时间点**:问题时间(日志定位锚点;description/comments 里有具体时间戳的优先取,精确到分)
- **复现步骤**:预期结果 + 实际结果 + 前提条件 + 复现次数/测试次数/测试结果
- **手机型号**:手机版本(如「iPhone 16 26.6.1」「iPhone 15 Pro iOS26.3(23D127)」;多次复现/多设备逐条列出)
- **设备/眼镜型号**:固件版本 + 设备名/型号(如「OS4.0.109.0.UQIECNXM」+ 设备名;多固件版本逐条)
- **APP 版本**:如「9.9.9(849)」
- **工单状态 / assignee / reporter / 创建时间 / 更新时间**
- **comments**:逐条(作者 + 时间 + 正文摘要,含飞书日志/云盘链接等)
- **附件清单**:每条 filename + size(bytes) + content_type + 本地路径
- **日志目录**:`<ISSUE_DIR>` 绝对路径(解压后 `.log` / `.ips` 所在;检出 `encrypt_*` 解密后明文在 `<ISSUE_DIR>/decryption/`)
- **飞书/外部文件链接**:description/comments 里出现的 `mi.feishu.cn/file/` / `feishu.cn/docx/` / `feishu.cn/wiki/` 等链接,单独列出(非 Jira 附件,本 skill 不下,交给 `feishu` skill)

Keep raw log analysis out of scope — this skill fetches info + files only; analysis is the caller's job.

## Common Mistakes
| Mistake | Reality |
|---|---|
| Anonymous `curl`/PAT direct to a Jira host to download attachment | CAS 302 → login HTML. Use the Safari fallback (Step 4) — Safari rides its live CAS session. |
| Download via `/rest/api/2/attachment/content/<id>` | Can return `HTTP 404` (XML ~139 B) for some attachments. Use the **`url` field** (`/secure/attachment/<id>/<filename>`) — it always serves the bytes. |
| Safari previews a video inline (no file lands) | `open location` only saves binary types. Use the `do JavaScript` blob fetch (4.2) to force-save video/audio. |
| `do JavaScript` errors: "enable Allow JavaScript from Apple Events" | The pref is off by default. `defaults write com.apple.Safari AllowJavaScriptFromAppleEvents -bool true` before, `defaults delete` after. |
| Safari auto-unzips a downloaded `.zip` (original moved to Trash) | Poll `~/.Trash` too by byte size; recover the `.zip`; remove the auto-extract folder in `~/Downloads`. |
| Expect `jira_download_attachments` to return file bytes/base64 | It returns a summary; bytes are in tool-results `mcp-JiraMCP-blob-*`. |
| Read the ~4 KB CAS HTML as "download failed" (MCP path) | It's the CAS interception page; MCP backend uses intranet. (If Safari navigation yields no file, Safari isn't logged in — log in first.) |
| Leave attachments in tool-results cache (MCP path) | `mv` to `<ISSUE_DIR>`, then delete blobs. |
| Multiple issues share one directory | One subdirectory per issue key. |
| Read zip/blob bytes as `.log` text | `unzip` first, read extracted `.log`. |
| Treat Safari fallback as inferior | Verified MORE complete than MCP: saves video/image attachments as real files (MCP `jira_get_issue_images` only returns inline vision content). Use it whenever `jira_download_attachments` fails OR images/video are missing. |
| Use a fixed `osascript delay` instead of the 4.3 poll loop | A fixed delay < actual download time misses large files (10MB+ video blob fetch can take >45s) and falsely reports failure, triggering wasteful re-downloads. Always use the 90×2s poll loop — it adapts to any download time. |
| `jira_download_attachments` "session expired" = total failure | read API (`jira_get_issue`) often still alive after download session expires (they share MCP session but fall out of sync). Go straight to Safari fallback (Step 4) and get manifest via read — don't hard-stop, don't retry blindly. |
| Feishu file links in description/comments silently missing | Jira attachment list (Step 3.2) only has Jira-uploaded files. `mi.feishu.cn/file/...` links in description/comments are NOT Jira attachments — this skill doesn't download them. Surface them to caller for the `feishu` skill / manual download. |

## Worked example — MCP success path
URL `https://jira-phone.mioffice.cn/browse/<ISSUE_KEY>` → host `jira-phone.mioffice.cn` → JiraMCP.
- `jira_get_issue(fields="*all")` → summary/description/steps/问题时间/APP version/固件 version/comments.
- `jira_get_issue(fields="attachment")` → N attachments (e.g. a log archive + a screen-recording video).
- `jira_download_attachments` → `{"success":true,"downloaded":N,"failed":[]}`.
- tool-results blobs matched by size → `mv` to `<ISSUE_DIR>`; `unzip` → `.log` files; delete blobs.
- Verify sizes match metadata. ✅

## Worked example — Safari fallback path

`jira_download_attachments` → `MCP server "JiraMCP" session expired` (read API `jira_get_issue` still worked — so it was the download-side auth that was stale, not the PAT).
- Manifest via `jira_get_issue(fields="attachment")` → 2 attachments: `debug_log.zip` (<size> B) + `screen_recording.mp4` (<size> B); captured both `url` fields.
- Tried `/rest/api/2/attachment/content/<id>` first → returned `HTTP 404` (XML ~139 B). **Switched to the `url` field** (`/secure/attachment/<id>/<filename>`).
- Enabled `AllowJavaScriptFromAppleEvents` via `defaults write`; opened a Safari tab on `https://jira-phone.mioffice.cn/browse/<ISSUE_KEY>` (same-origin + session); `do JavaScript` blob-fetched each `url` with `credentials:'include'` → `anchor.download=<filename>` → both files byte-exact in `~/Downloads/`.
- `.zip` was also auto-unzipped by Safari (original moved to `~/.Trash`) — recovered from `~/.Trash` by byte size; removed the auto-extract folder.
- Moved both into `<ISSUE_DIR>` with original filenames; `wc -c` == manifest sizes ✅; `unzip` (incl. nested zips); closed the Safari tab; `defaults delete AllowJavaScriptFromAppleEvents`. Dir ready for analysis. ✅

Lesson: the content endpoint 404s on some attachments — always use the `url` field. And `do JavaScript` blob fetch is the one method that reliably saves video (which Safari otherwise previews inline).
