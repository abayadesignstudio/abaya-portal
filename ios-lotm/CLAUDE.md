# Life of the Mind (LOTM): working notes for Claude

A private Christian reading club (about 16 members): an iPhone/iPad app and the website lotmstudy.org.
The same file lives in both repos (`life-of-the-mind/CLAUDE.md` and `abaya-portal/ios-lotm/CLAUDE.md`); keep them in step.
Last updated Dec 19, 2026 (iOS build 206).

## Working with Joshua (the owner, an administrator)
- Usually on his phone. Short, direct, unsugarcoated answers; lead with the answer; no flattery.
- **"LD" means "Let's discuss": change nothing until he says "go" or "proceed".** Otherwise do direct instructions without asking.
- Test before reporting done. Never claim an app change works on a device: say "compiled and uploaded, not run on a phone". Apple needs about 10 minutes to process a build.
- No passwords, API keys or secrets in chat or in files. Keys live in Supabase Vault and GitHub secrets. Never read or repeat them.
- Ask first before: changing TestFlight/App Store accounts, publishing or unpublishing content, changing members' account settings, or touching members' data (posts, reservations, reads). The auto-mode safety check blocks deletes and edits of real members' data; don't work around a block, ask him.
- Feature work needs his call; stability work and bug fixes don't.

## Where things live
- **Website**: repo `jabaya7175-ai/life-of-the-mind` (private). React/Vite in `app/` builds to `next/`: run `npx tsc --noEmit -p .` and `npm run build` in `app/`, and **commit `next/` with every change**. Cloudflare Pages serves lotmstudy.org from `main` in about a minute. Hash routes: `lotmstudy.org/next/#/book/<id>`, `#/reading`, `#/post/<id>`.
  - `functions/`: Cloudflare Pages functions (`fetch-metadata.js` link previews, book lookup).
  - `christmas/index.html`: the public concert-ticket page.
  - `supabase/migrations/`: database changes made from Dec 19 on (earlier ones only live in the database).
  - `supabase/functions/`: edge functions (`christmas` tickets, `define` vocabulary). Deploy with the Supabase tools; check the live version matches the repo first.
  - Repo root: the **original site** (about 9,500 lines of `*.js`, still served for email sign-in links and `?classic`), plus old SQL scripts and duplicate files. Slated for removal; don't build on it.
- **iPhone/iPad app**: repo `abayadesignstudio/abaya-portal` (**public**: no member names, emails or screenshots in it), folder `ios-lotm/` (XcodeGen `project.yml`, SwiftUI, iOS 18). The rest of that repo is other apps (Abaya portal, health); leave them alone.
- **Database**: Supabase project `keyelnsyogvcxolrmbey`. The blog Notes & Asides is a different project (`cxsyqbvcqkuiidmcqrxo`).
- Another Claude session sometimes commits to both repos: always `git pull --rebase` before committing.

## Building and checking the app
- Workflow `.github/workflows/ios-lotm.yml` runs on every push under `ios-lotm/`: job `test` (simulator UI tests, scheme `LOTMWalk`) must pass before job `build` uploads to TestFlight. About 30 min; builds run one at a time (a newer pending run cancels the older pending one).
- Watch: `gh api repos/abayadesignstudio/abaya-portal/actions/workflows/ios-lotm.yml/runs?per_page=1`, then `/actions/runs/<id>/jobs` and `/actions/jobs/<job>/logs`. Artifacts can't be downloaded from the sandbox: the tests print the screen's accessibility tree into the log as `TREE[...]` lines. The repo and its logs are public: the printout replaces every label and value with its length (except the test member's own "LOTM test" text and the app's own words, `redact` in the tests), and no screenshots are uploaded. Keep it that way.
- 23 checks in `ios-lotm/UITests/LOTMUITests.swift`: opening, sign-in, staying signed in, wrong password, feed, likes across reopening, posting, a bullet alone can't post, delete/Undo/Recently deleted/Restore, notes, Drafting Board, screens open, older posts load, book page, a post's book, past tickets, live updates (the test signs in a second time itself and posts, likes, unlikes, deletes), swipe back from 30 pt in, quoting a post, a draft saved, opened from Settings and posted, who can reply (the menu row only opens the choices; the writer starts at Anyone), quick taps on the heart and bookmark, a post's look (date and time, no category, spread buttons, a half-width photo that opens full screen and closes), the chat list, typing bar and top bar (never sends; the test member has no chat keys, so only the list is checked until it does); posting includes editing in the native writer. Add a check with every fix.
- Website check, as the test member in a real browser: Actions → "LOTM: check the website" (`.github/workflows/lotm-web-check.yml`, script `ios-lotm/webcheck/check.mjs`). 38 checks, including quick taps on the heart and the reply choice on the seeded post (left as found), and a post's look and photo thumbnail.
- **Test member** "LOTM Test" (`9b7171bd-5b16-4765-94e8-db3ebd1b437f`), credentials only in GitHub secrets `LOTM_TEST_EMAIL`/`LOTM_TEST_PASSWORD`. `profiles.test_account = true`; restrictive policies hide its posts, likes, comments and reviews from members; its notifications are suppressed. The app's checks use the book *Leisure*; the website check uses *Poetics* (they run at the same time and must not share a book). Clean up test posts afterwards (`asides` and `deleted_asides` where `user_id` is the test member), **but keep the seeded post "LOTM test book link: a post tagged with Leisure"** (`c3a53f64-…`): the website check's sign-in step waits for it. Also keep its past concert ticket (no. 35, reserved Dec 19 with `reserve_concert_tickets`): the "past tickets" checks need it.
- Test-only launch arguments: `-lotmStill YES` (header animation holds still), `-lotmPage N` (feed page size), `-lotmOpenBook <edition id>`.

## Swift pitfalls that have cost builds
- One property per line for property wrappers: `@State private var a = 0, b = 0` does not compile.
- Literal dictionaries for JSON: give mixed ones `as [String: Any]`, and write `NSNull()` for nil, never a Swift optional.
- XCUITest waits for the app to be idle: anything that animates forever (spinners, Canvas timelines) makes UI queries time out.

## How the app is built (Dec 19)
- **Native**: sign-in and session (`Session.swift`: the session lives in the Keychain and only the app renews it), posting and editing (`Composer.swift`, `Publish`; Edit opens the same writer filled in, saved by the `edit_post` RPC; quoting opens it with the quoted post shown and saves `quote_of_id`; both open from the post menu's `onDismiss`; Cancel → Save draft writes `post_drafts`, the list the website shares, and Settings › Drafts opens post drafts in the same writer; posting or deleting removes the draft), feed (`Feed.swift`, `FeedData.swift`: pages of 60 from `feed_page`, paged by the oldest post's time; saved copy kept in step with likes; `Live.swift`: Realtime connection for live posts, likes and replies), post screen, chat (end-to-end encrypted), notebook, library, book page (`Book.swift`), Drafting Board, directory, notifications, search, settings, devotionals, tickets.
- **Likes and saves** (`Reactions.swift`; website `app/src/lib/reactions.ts`): each tap sends what the member wants (liked / not liked), never "flip it"; one request at a time per post, last tap wins; a like already there is no error (insert with ignore-duplicates); every screen's copy updates at once (`.lotmReaction` / `lotm:reaction`); a failure shows a message and reloads the post. Don't write likes or saves any other way.
- **Posts look** (app and website): the name in bold with "@username" smaller and dimmer (only if the member set one, in Edit profile; Joshua chose not to fill them in for members); the date and time ("Today, 3:21 PM", "Dec 19, 3:21 PM", "Dec 19, 2025, 3:21 PM": `stamp`), never "5h" or a category ("Reflection" etc.); Reply, Like, Save, Share as bare 24 pt icons spread across the card, each in the same 66 × 44 slot with its count after the icon, so they sit evenly whatever the counts (`ActionStyle`, website `.act`). Photos are thumbnails about half the card wide in a standard shape (3:4, 4:3 or 1:1, from the photo), and open full screen by growing out of the thumbnail (app: the iOS 18 zoom transition; website: `Lightbox` `from`).
- **Who can reply** changes only when a choice is picked (post menu: the row opens Everyone / No one; writer: a dialog), the change is checked against the server, and the writer never remembers it between posts. Feed-card buttons are spread out with open card between them, so a tap meant to open a post lands between buttons.
- **Chat** (`Chat.swift`) is drawn like Messages in the club's colours (Joshua chose this over iMessage blue): the send arrow inside the field, shown only with something to send; a 38 pt frosted + with 12 pt before the field; the top bar is GroupMe-style and left-aligned (frosted back with unread count, picture, bold name, "n people · names" with a padlock, Photos & files and Members buttons); no blurred bands: the page colour fades in under the top and typing bars, only the buttons are frosted; in groups, others' messages have their photo beside the last of a run and their name above the first; a run within a minute stacks tight with one tail; reactions as a small badge; the list has search, an unread dot, time and ›.
- **Chat speed**: a chat is started in one call (`create_conversation`: the chat and its members) and opens at once, its key made while it slides in; unread counts for every chat come from one call (`chat_unread`). Both RPCs run as the caller.
- **Skeleton screens** (`Shimmer`, `PostSkeleton`, `ListSkeleton`, `ChatSkeleton` in `Theme.swift`): every screen that loads shows its shape in soft blocks instead of "Loading…" or a spinner (feed, post, chat list and chat, notifications, saved posts, notes, library, book page). The shimmer holds still with Reduce Motion and under `-lotmStill`; skeletons carry the identifier `skeleton`.
- Sliding screens (`presentSlide`, `SlideHost`): swipe back from anywhere within 44 pt of the left edge, ahead of the page's own drags (as in Messages).
- **Still on the hidden web page** (a WKWebView running the website): editing articles and voice notes, article drafts, articles, the devotion editor, member pages, saving the phone's notification token. The page borrows the app's session: its renewals go to the app through the `auth` message handler (`viaApp` in `app/src/lib/supabase.ts`), so the two never spend one renewal token.
- Builds below `app_min_build` (now 204) are refused by the database when they like, save, reply, report or delete.

## Data notes
- **One record per book: `editions`.** `current_reads` (shelves: want/reading/finished), `books_read` (club's past books), `club_updates` (study schedule), `private_notes` and `asides.selected_edition_id` all point to it; triggers fill `edition_id` from a title (`book_for`, `book_key`). ISBN, author and pages are optional. Ratings and reviews: `book_reviews`. RPCs: `book_page`, `set_shelf`, `review_book`.
- **Feed: `feed_page(p_limit, p_before, p_user, p_ids, p_saved, p_top)`** returns a JSON array of posts with likes, liked, replies, saved, continuations, tags, poll, quoted, book, in one call, as the caller (row policies apply). App and website both use it (`loadPosts` in `app/src/lib/posts.ts`).
- **Editing: `edit_post(p_id, p_body, p_body_html, p_link, p_images, p_policy, p_edition, p_tags, p_mentions)`**: one transaction (revision kept, post updated, topics replaced, new @-tags). As the caller; the 5-minute window (`limit_edit_window`) applies. Not for articles or voice notes.
- Realtime publishes `asides`, `aside_likes`, `comments` (and `messages`, `notifications`). A deleted like or reply arrives with its id only, so clients recount the posts on screen.
- Deleted posts and notes are kept 30 days (`deleted_asides`, `deleted_notes`; `restore_aside`, `restore_note`).
- Posts made only of list or quote marks are refused (`refuse_empty_post`).
- Concert tickets (`concert_tickets`, edge function `christmas`): once the event is over, tickets are archived for everyone (no reserving or releasing; still open as PDFs; "Past tickets" in My Library).
- Seasonal header schedule: `header_seasons`.

## Plan (agreed with Joshua)
1. ~~Native sign-in and posting~~ (build 180).
2. ~~Book page, shelves, ratings, reviews~~ (build 182).
3. ~~Feed from one database call; live updates for posts, likes and replies~~ (build 194).
4. **In progress**: post editing (build 199), quoting (build 200) and drafts (build 201) done; likes/saves/reply-setting fixes (build 204). Next: articles, the devotion editor, member pages, notification token; then move the last web-page screens into the app; remove the hidden web view.
5. Clean-up: retire the original site, dead tables (`notebook_entries`, `quotes`, `quote_tags`, `seasonal_headers`, weekly-pin likes/comments, page-builder tables), duplicate files; merge duplicate Swift types (two post models, seven book types, three photo strips).
Also open: reposts; video; Goodreads activity in the feed and profiles; a photo post whose picture is stored in `thumbnail_url` shows empty; two open reports on it.
