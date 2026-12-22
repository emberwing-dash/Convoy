-- 20261222000000_ride_lifecycle.sql
-- Additive, backward-compatible migration for the Meetup / Active Ride / Return Home / Completed lifecycle.
--
-- Privacy guarantees:
--   • High-frequency GPS coordinates are NEVER persisted in this table (they remain on ephemeral Realtime channels).
--   • Private return-home destination coordinates and addresses are NEVER stored in shared tables.
--   • Only durable lifecycle phases and participant statuses are persisted.
--
-- Authorization guarantees:
--   • Only accepted members or the ride organiser can read participant statuses.
--   • A rider can only write their own participant status row.
--   • Only the ride organiser can update the ride's lifecycle phase or meetup configuration.
--
-- Does NOT drop, rename, or alter existing columns/tables.

begin;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Optional meetup & lifecycle metadata on public.rides
-- ─────────────────────────────────────────────────────────────────────────────
alter table public.rides add column if not exists meetup_name text;
alter table public.rides add column if not exists meetup_lat double precision;
alter table public.rides add column if not exists meetup_lon double precision;
alter table public.rides add column if not exists meetup_radius_m double precision not null default 120;
alter table public.rides add column if not exists meetup_dwell_s double precision not null default 12;
alter table public.rides add column if not exists lifecycle_phase text not null default 'meetup';
alter table public.rides add column if not exists official_started_at timestamptz;
alter table public.rides add column if not exists return_started_at timestamptz;
alter table public.rides add column if not exists lifecycle_completed_at timestamptz;

alter table public.rides drop constraint if exists rides_lifecycle_phase_check;
alter table public.rides add constraint rides_lifecycle_phase_check
  check (lifecycle_phase in ('meetup', 'active', 'returnHome', 'completed'));

alter table public.rides drop constraint if exists rides_meetup_radius_check;
alter table public.rides add constraint rides_meetup_radius_check
  check (meetup_radius_m >= 20 and meetup_radius_m <= 5000);

alter table public.rides drop constraint if exists rides_meetup_dwell_check;
alter table public.rides add constraint rides_meetup_dwell_check
  check (meetup_dwell_s >= 0 and meetup_dwell_s <= 600);

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Durable participant status table (NO raw GPS, NO private home destinations)
-- ─────────────────────────────────────────────────────────────────────────────
create table if not exists public.ride_participant_statuses (
  ride_id                  uuid not null references public.rides(id) on delete cascade,
  user_id                  uuid not null references auth.users(id) on delete cascade,
  status                   text not null default 'unknown',
  location_sharing_enabled boolean not null default false,
  arrived_at               timestamptz,
  ready_at                 timestamptz,
  returning_started_at     timestamptz,
  reached_home_at          timestamptz,
  updated_at               timestamptz not null default now(),
  primary key (ride_id, user_id),
  constraint ride_participant_statuses_status_check
    check (status in ('approaching', 'arrived', 'ready', 'riding', 'returning', 'reachedHome', 'notAttending', 'unknown'))
);

create index if not exists idx_ride_participant_statuses_ride
  on public.ride_participant_statuses (ride_id, updated_at desc);

create index if not exists idx_ride_participant_statuses_user
  on public.ride_participant_statuses (user_id, updated_at desc);

alter table public.ride_participant_statuses enable row level security;

-- Read: accepted ride members or the ride organiser only.
drop policy if exists "ride members read participant statuses" on public.ride_participant_statuses;
create policy "ride members read participant statuses"
  on public.ride_participant_statuses
  for select
  to authenticated
  using (
    user_id = (select auth.uid())
    or exists (
      select 1 from public.rides r
      where r.id = ride_participant_statuses.ride_id
        and r.organiser_id = (select auth.uid())
    )
    or exists (
      select 1 from public.ride_members m
      where m.ride_id = ride_participant_statuses.ride_id
        and m.user_id = (select auth.uid())
        and m.status = 'accepted'
    )
  );

-- Insert: rider can insert ONLY their own row if they are an accepted member or organiser.
drop policy if exists "riders insert own participant status" on public.ride_participant_statuses;
create policy "riders insert own participant status"
  on public.ride_participant_statuses
  for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and (
      exists (
        select 1 from public.rides r
        where r.id = ride_participant_statuses.ride_id
          and r.organiser_id = (select auth.uid())
      )
      or exists (
        select 1 from public.ride_members m
        where m.ride_id = ride_participant_statuses.ride_id
          and m.user_id = (select auth.uid())
          and m.status = 'accepted'
      )
    )
  );

-- Update: rider can update ONLY their own row.
drop policy if exists "riders update own participant status" on public.ride_participant_statuses;
create policy "riders update own participant status"
  on public.ride_participant_statuses
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

grant select, insert, update on public.ride_participant_statuses to authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Organiser-only RPC to transition ride lifecycle phase safely
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.transition_ride_lifecycle(
  p_ride_id uuid,
  p_phase text,
  p_meetup_name text default null,
  p_meetup_lat double precision default null,
  p_meetup_lon double precision default null,
  p_meetup_radius_m double precision default null,
  p_meetup_dwell_s double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_ride public.rides;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '28000';
  end if;

  if p_phase not in ('meetup', 'active', 'returnHome', 'completed') then
    raise exception 'invalid_phase' using errcode = '22023';
  end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found then
    raise exception 'ride_not_found' using errcode = 'P0002';
  end if;

  if v_ride.organiser_id <> v_uid then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  update public.rides
  set
    lifecycle_phase = p_phase,
    meetup_name = coalesce(p_meetup_name, meetup_name),
    meetup_lat = coalesce(p_meetup_lat, meetup_lat),
    meetup_lon = coalesce(p_meetup_lon, meetup_lon),
    meetup_radius_m = coalesce(greatest(20, least(5000, p_meetup_radius_m)), meetup_radius_m),
    meetup_dwell_s = coalesce(greatest(0, least(600, p_meetup_dwell_s)), meetup_dwell_s),
    official_started_at = case when p_phase = 'active' then coalesce(official_started_at, now()) else official_started_at end,
    return_started_at = case when p_phase = 'returnHome' then coalesce(return_started_at, now()) else return_started_at end,
    lifecycle_completed_at = case when p_phase = 'completed' then coalesce(lifecycle_completed_at, now()) else lifecycle_completed_at end
  where id = p_ride_id
  returning * into v_ride;

  return jsonb_build_object(
    'ride_id', v_ride.id,
    'phase', v_ride.lifecycle_phase,
    'official_started_at', v_ride.official_started_at,
    'return_started_at', v_ride.return_started_at,
    'completed_at', v_ride.lifecycle_completed_at
  );
end;
$$;

revoke all on function public.transition_ride_lifecycle(uuid, text, text, double precision, double precision, double precision, double precision) from public, anon;
grant execute on function public.transition_ride_lifecycle(uuid, text, text, double precision, double precision, double precision, double precision) to authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Upsert participant status RPC (self only, no private destination stored)
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.upsert_participant_ride_status(
  p_ride_id uuid,
  p_status text,
  p_location_sharing_enabled boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_is_member boolean;
  v_row public.ride_participant_statuses;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '28000';
  end if;

  if p_status not in ('approaching', 'arrived', 'ready', 'riding', 'returning', 'reachedHome', 'notAttending', 'unknown') then
    raise exception 'invalid_status' using errcode = '22023';
  end if;

  v_is_member := exists (
    select 1 from public.rides where id = p_ride_id and organiser_id = v_uid
  ) or exists (
    select 1 from public.ride_members where ride_id = p_ride_id and user_id = v_uid and status = 'accepted'
  );

  if not v_is_member then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  insert into public.ride_participant_statuses (
    ride_id, user_id, status, location_sharing_enabled,
    arrived_at, ready_at, returning_started_at, reached_home_at, updated_at
  )
  values (
    p_ride_id, v_uid, p_status, coalesce(p_location_sharing_enabled, false),
    case when p_status in ('arrived', 'ready') then now() else null end,
    case when p_status = 'ready' then now() else null end,
    case when p_status = 'returning' then now() else null end,
    case when p_status = 'reachedHome' then now() else null end,
    now()
  )
  on conflict (ride_id, user_id) do update set
    status = excluded.status,
    location_sharing_enabled = excluded.location_sharing_enabled,
    arrived_at = coalesce(ride_participant_statuses.arrived_at, excluded.arrived_at),
    ready_at = coalesce(ride_participant_statuses.ready_at, excluded.ready_at),
    returning_started_at = coalesce(ride_participant_statuses.returning_started_at, excluded.returning_started_at),
    reached_home_at = coalesce(ride_participant_statuses.reached_home_at, excluded.reached_home_at),
    updated_at = now()
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.upsert_participant_ride_status(uuid, text, boolean) from public, anon;
grant execute on function public.upsert_participant_ride_status(uuid, text, boolean) to authenticated;

commit;
