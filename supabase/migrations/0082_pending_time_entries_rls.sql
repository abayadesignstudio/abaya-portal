-- Applied Dec 19, 2026. The only table without row-level security; it has no API grants,
-- so this is defence in depth: a mistaken grant would still be denied by default.
alter table private.pending_time_entries enable row level security;
