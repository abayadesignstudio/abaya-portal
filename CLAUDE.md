# Compact instructions

When compacting or summarising this conversation (manual /compact or autocompact), write the summary as a session handoff in exactly this structure, in plain, direct prose. Never include client names, email addresses, invoice numbers, amounts, keys, tokens or passwords: say where to look them up instead (the portal, the database).

```
# <Project>: session handoff

Written <YYYY-MM-DD>. Covers <one line: span of work this summary covers>. <Privacy note: what was left out and where to find it.>

## 1. The goal
<The overall goal in one or two sentences, then a numbered list of the threads worked on this session.>

## 2. Where things stand
<State before the table, e.g. what is committed, pushed, deployed.>

| Area | State | Verified how |
| --- | --- | --- |
<One row per piece of work. "Verified how" says exactly what was checked and what was NOT (compiled only, typecheck only, checked in browser, not run on a device, etc.). Never overstate.>

Standing rules still in force:
<Bullets: every rule the user set that still applies (approval gates, repo rules, wording conventions, etc.).>

## 3. The files involved
<Repo name and layout, then bold group headings with bullets: `path`: what it holds and the key names inside.>

## 4. What changed this session
<Bold group headings with bullets of concrete changes, including deliberate deviations from any spec and why.>

## 5. What failed and why
<One bullet per failure: **FAILED: <what>.** Cause. How it was fixed. Mark unresolved ones **FAILED (not fixed)**. Also list things that looked like failures but were not, and why.>

## 6. What to do next
<Numbered, most important first. Each item bold-led, with the concrete check or decision. Group open questions for the user under one item.>
```

Keep the exact state of any task in progress (files being edited, commands pending, the user's latest request) in section 2 or 6 so work can continue without re-asking.
