-- 0079 Each personal calendar has its own colour (default the green the web calendar already used), chosen by its
-- owner in My account -> Other calendars. The owner's own view shows that calendar's events in it, on the web and in
-- the iPhone app; coworkers still see shared personal events in the owner's person colour.
alter table public.personal_calendars
  add column if not exists color text not null default '#4f7a35';
alter table public.personal_calendars drop constraint if exists personal_calendars_color_check;
alter table public.personal_calendars add constraint personal_calendars_color_check check (color ~ '^#[0-9a-fA-F]{6}$');
