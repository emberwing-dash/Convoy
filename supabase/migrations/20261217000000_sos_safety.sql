-- 20261217000000_sos_safety.sql — SOS & Safety: emergency contacts, Medical ID, SOS lifecycle.
--
--   emergency_contacts   NEW  a rider's own contacts (name, phone, relation, optional linked Convoy rider)
--   medical_ids          NEW  a rider's own Medical ID (blood type, allergies, medications, conditions, notes)
--   sos_events           + accuracy, status (active|resolved), resolved_at
--   raise_sos()          now works without a ride, keeps the GPS accuracy, and alerts linked contacts too
--   notify_sos()         alerts ride members AND emergency contacts who use Convoy (critical push)
--   resolve_sos()        NEW  "I'm safe": closes the SOS and tells the same people (normal push)
--   notifications.kind   + 'sos_resolved'
--
-- Both new tables are visible only to their owner (RLS). Nothing here reads or exposes another rider's data.

begin;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Emergency contacts
-- ─────────────────────────────────────────────────────────────────────────────
create table if not exists public.emergency_contacts (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  name           text not null check (length(btrim(name)) between 1 and 80),
  phone          text not null check (phone ~ '^\+?[0-9]{6,15}$'),
  relation       text not null default '' check (length(relation) <= 40),
  linked_user_id uuid references public.profiles(id) on delete set null,
  is_primary     boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index if not exists emergency_contacts_user_idx on public.emergency_contacts (user_id, created_at);
create index if not exists emergency_contacts_linked_idx on public.emergency_contacts (linked_user_id) where linked_user_id is not null;
create unique index if not exists emergency_contacts_one_primary on public.emergency_contacts (user_id) where is_primary;
alter table public.emergency_contacts enable row level security;
drop policy if exists emergency_contacts_own on public.emergency_contacts;
create policy emergency_contacts_own on public.emergency_contacts for all
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.emergency_contacts to authenticated;

-- At most 10 contacts per rider.
create or replace function public.emergency_contacts_limit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.emergency_contacts where user_id = new.user_id) >= 10 then
    raise exception 'contact_limit' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists trg_emergency_contacts_limit on public.emergency_contacts;
create trigger trg_emergency_contacts_limit before insert on public.emergency_contacts
  for each row execute function public.emergency_contacts_limit();

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Medical ID
-- ─────────────────────────────────────────────────────────────────────────────
create table if not exists public.medical_ids (
  user_id      uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  blood_type   text check (blood_type in ('A+','A-','B+','B-','AB+','AB-','O+','O-')),
  organ_donor  boolean not null default false,
  allergies    text[] not null default '{}',
  medications  text[] not null default '{}',
  conditions   text[] not null default '{}',
  notes        text not null default '' check (length(notes) <= 500),
  updated_at   timestamptz not null default now(),
  check (cardinality(allergies) <= 20 and cardinality(medications) <= 20 and cardinality(conditions) <= 20)
);
alter table public.medical_ids enable row level security;
drop policy if exists medical_ids_own on public.medical_ids;
create policy medical_ids_own on public.medical_ids for all
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.medical_ids to authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. SOS lifecycle
-- ─────────────────────────────────────────────────────────────────────────────
alter table public.sos_events add column if not exists accuracy double precision;
alter table public.sos_events add column if not exists status text not null default 'active';
alter table public.sos_events add column if not exists resolved_at timestamptz;
alter table public.sos_events drop constraint if exists sos_events_status_check;
alter table public.sos_events add constraint sos_events_status_check check (status in ('active','resolved'));
create index if not exists sos_events_user_created_idx on public.sos_events (user_id, created_at desc);

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind = any (array[
  'ride_join_request','ride_join_accepted','ride_join_declined',
  'new_follower','post_like','post_comment','new_post',
  'friend_request','friend_accepted',
  'crew_invite','crew_joined','crew_member_left',
  'ride_invite','ride_updated','ride_started','ride_completed','ride_cancelled',
  'sos','sos_resolved','achievement'
]));

-- "I'm safe" is never muted by notification preferences, like SOS itself (but it's a normal push, not critical).
create or replace function public.notification_category(p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('sos','sos_resolved') then 'sos'
    when p_kind like 'ride_%' then 'rides'
    when p_kind like 'crew_%' then 'crews'
    when p_kind in ('friend_request','friend_accepted','new_follower') then 'friends'
    when p_kind in ('post_like','post_comment','new_post') then 'community'
    when p_kind = 'achievement' then 'achievements'
    else 'other' end
$$;

-- Everyone an SOS goes to: accepted riders on the ride + emergency contacts who use Convoy.
create or replace function public.sos_recipients(p_user uuid, p_ride uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select user_id from public.ride_members
   where p_ride is not null and ride_id = p_ride and status = 'accepted' and user_id <> p_user
  union
  select linked_user_id from public.emergency_contacts
   where user_id = p_user and linked_user_id is not null and linked_user_id <> p_user
$$;
revoke all on function public.sos_recipients(uuid, uuid) from public, anon, authenticated;

create or replace function public.raise_sos(p_ride_id uuid, p_lat double precision, p_lon double precision, p_accuracy double precision)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_member boolean;
  v_id uuid;
  v_recent uuid;
  v_ride uuid;
  v_count int;
begin
  if v_uid is null then raise exception 'unauthenticated'; end if;
  v_member := p_ride_id is not null and exists (
    select 1 from public.ride_members where ride_id = p_ride_id and user_id = v_uid and status = 'accepted');
  v_ride := case when v_member then p_ride_id end;
  -- One active alert per rider per minute: repeated taps don't spam anyone.
  select id into v_recent from public.sos_events
   where user_id = v_uid and status = 'active' and created_at > now() - interval '1 minute'
   order by created_at desc limit 1;
  select count(*) into v_count from public.sos_recipients(v_uid, v_ride);
  if v_recent is not null then
    return jsonb_build_object('sos_id', v_recent, 'status', 'already_sent', 'notified', v_count > 0, 'recipients', v_count);
  end if;
  insert into public.sos_events (user_id, ride_id, lat, lon, accuracy)
  values (v_uid, v_ride,
          case when p_lat between -90 and 90 then p_lat end,
          case when p_lon between -180 and 180 then p_lon end,
          case when p_accuracy between 0 and 100000 then p_accuracy end)
  returning id into v_id;
  return jsonb_build_object('sos_id', v_id, 'status', 'recorded', 'notified', v_count > 0, 'recipients', v_count);
end $$;
revoke all on function public.raise_sos(uuid,double precision,double precision,double precision) from public, anon;
grant execute on function public.raise_sos(uuid,double precision,double precision,double precision) to authenticated;

create or replace function public.notify_sos()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r uuid; v_body text;
begin
  v_body := case when new.lat is not null and new.lon is not null
                 then 'Last position ' || round(new.lat::numeric, 5) || ', ' || round(new.lon::numeric, 5)
                      || ' · maps.apple.com/?q=' || round(new.lat::numeric, 5) || ',' || round(new.lon::numeric, 5)
                 else 'Open Convoy to see their last position.' end;
  for r in select public.sos_recipients(new.user_id, new.ride_id) loop
    perform public.notify_user(r, new.user_id, 'sos', p_ride => new.ride_id, p_body => v_body, p_dedupe => interval '1 minute');
  end loop;
  return new;
end $$;
drop trigger if exists trg_notify_sos on public.sos_events;
create trigger trg_notify_sos after insert on public.sos_events
  for each row execute function public.notify_sos();

-- "I'm safe": closes my active SOS and tells everyone who was alerted.
create or replace function public.resolve_sos(p_sos_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := (select auth.uid()); v_ev public.sos_events; r uuid;
begin
  if v_uid is null then raise exception 'unauthenticated'; end if;
  update public.sos_events set status = 'resolved', resolved_at = now()
   where id = p_sos_id and user_id = v_uid and status = 'active'
  returning * into v_ev;
  if not found then return jsonb_build_object('status', 'not_active'); end if;
  for r in select public.sos_recipients(v_uid, v_ev.ride_id) loop
    perform public.notify_user(r, v_uid, 'sos_resolved', p_ride => v_ev.ride_id,
                               p_body => (select coalesce(nullif(display_name, ''), username, 'Your rider') from public.profiles where id = v_uid)
                                         || ' is safe. Their SOS has been cancelled.',
                               p_dedupe => interval '1 minute');
  end loop;
  return jsonb_build_object('status', 'resolved');
end $$;
revoke all on function public.resolve_sos(uuid) from public, anon;
grant execute on function public.resolve_sos(uuid) to authenticated;

commit;
