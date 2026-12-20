-- 20261216000000_discover_reviews.sql — rider reviews for Discover places and routes.
-- REVIEW-ONLY: not deployed. Apply to production only with explicit approval.
--
-- One review per rider per place/route (they can edit it). Anyone signed in can read reviews; a rider can only
-- write, change or delete their own. Ratings are 1–5; text is optional and capped.

create table if not exists public.discover_reviews (
    id          uuid primary key default gen_random_uuid(),
    target_kind text not null check (target_kind in ('place', 'route')),
    target_id   text not null check (length(target_id) between 1 and 200),
    user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
    author_name text not null default 'Rider' check (length(author_name) between 1 and 60),
    rating      smallint not null check (rating between 1 and 5),
    body        text not null default '' check (length(body) <= 2000),
    created_at  timestamptz not null default now(),
    updated_at  timestamptz not null default now(),
    unique (target_kind, target_id, user_id)
);

create index if not exists discover_reviews_target_idx on public.discover_reviews (target_kind, target_id, created_at desc);

alter table public.discover_reviews enable row level security;

drop policy if exists "reviews readable by signed-in riders" on public.discover_reviews;
create policy "reviews readable by signed-in riders" on public.discover_reviews
    for select to authenticated using (true);

drop policy if exists "riders add their own review" on public.discover_reviews;
create policy "riders add their own review" on public.discover_reviews
    for insert to authenticated with check (user_id = (select auth.uid()));

drop policy if exists "riders edit their own review" on public.discover_reviews;
create policy "riders edit their own review" on public.discover_reviews
    for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "riders delete their own review" on public.discover_reviews;
create policy "riders delete their own review" on public.discover_reviews
    for delete to authenticated using (user_id = (select auth.uid()));

revoke all on public.discover_reviews from anon;
grant select, insert, update, delete on public.discover_reviews to authenticated;

-- Average and count per target, for list badges (security invoker: respects RLS).
create or replace view public.discover_review_summary with (security_invoker = true) as
    select target_kind, target_id, round(avg(rating)::numeric, 2) as average, count(*)::int as review_count
    from public.discover_reviews group by target_kind, target_id;
revoke all on public.discover_review_summary from anon;
grant select on public.discover_review_summary to authenticated;

create or replace function public.discover_reviews_touch() returns trigger
    language plpgsql set search_path = '' as $$
begin
    new.updated_at := now();
    return new;
end $$;

drop trigger if exists discover_reviews_touch on public.discover_reviews;
create trigger discover_reviews_touch before update on public.discover_reviews
    for each row execute function public.discover_reviews_touch();

-- Rollback:
--   drop trigger if exists discover_reviews_touch on public.discover_reviews;
--   drop function if exists public.discover_reviews_touch();
--   drop view if exists public.discover_review_summary;
--   drop table if exists public.discover_reviews;
