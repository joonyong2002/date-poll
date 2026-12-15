-- Run once in the Supabase SQL editor. Never publish the generated invitation URL.
begin;
create table if not exists public.friend_poll_events (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  invite uuid not null unique default gen_random_uuid(),
  title text not null,
  starts date not null,
  ends date not null,
  check (ends >= starts and ends - starts <= 90)
);
create table if not exists public.friend_poll_responses (
  event_id uuid not null references public.friend_poll_events(id) on delete cascade,
  editor uuid not null,
  name text not null check (char_length(name) between 1 and 20),
  days date[] not null,
  updated_at timestamptz not null default now(),
  primary key(event_id, editor)
);
alter table public.friend_poll_events enable row level security;
alter table public.friend_poll_responses enable row level security;
revoke all on public.friend_poll_events, public.friend_poll_responses from public, anon, authenticated;

create or replace function public.friend_poll_read(p_token uuid, p_editor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ev public.friend_poll_events%rowtype;
begin
  select * into ev from public.friend_poll_events where invite = p_token;
  if not found or p_editor is null then raise exception 'Invalid invitation'; end if;
  return jsonb_build_object('title',ev.title,'starts',ev.starts,'ends',ev.ends,
    'responses',coalesce((select jsonb_agg(jsonb_build_object('name',r.name,'days',r.days,'mine',r.editor=p_editor) order by r.name,r.updated_at)
      from public.friend_poll_responses r where r.event_id=ev.id),'[]'::jsonb));
end; $$;

create or replace function public.friend_poll_save(p_token uuid, p_editor uuid, p_name text, p_days date[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ev public.friend_poll_events%rowtype;
begin
  select * into ev from public.friend_poll_events where invite=p_token for update;
  if not found or p_editor is null then raise exception 'Invalid invitation'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 1 and 20 or p_days is null
    or cardinality(p_days)>91 or exists(select 1 from unnest(p_days) d where d is null or d<ev.starts or d>ev.ends)
  then raise exception 'Invalid response'; end if;
  if not exists(select 1 from public.friend_poll_responses where event_id=ev.id and editor=p_editor)
    and (select count(*) from public.friend_poll_responses where event_id=ev.id)>=100
  then raise exception 'Response limit reached'; end if;
  insert into public.friend_poll_responses(event_id,editor,name,days) values
    (ev.id,p_editor,btrim(p_name),array(select distinct d from unnest(p_days) d order by d))
  on conflict(event_id,editor) do update set name=excluded.name,days=excluded.days,updated_at=now();
  return public.friend_poll_read(p_token,p_editor);
end; $$;

revoke all on function public.friend_poll_read(uuid,uuid), public.friend_poll_save(uuid,uuid,text,date[]) from public, anon, authenticated;
grant execute on function public.friend_poll_read(uuid,uuid), public.friend_poll_save(uuid,uuid,text,date[]) to anon, authenticated;
insert into public.friend_poll_events(slug,title,starts,ends)
values ('year-end-2026','송년회 · 신년회 날짜 투표','2026-12-18','2027-01-10')
on conflict(slug) do nothing;
commit;
select 'https://joonyong2002.github.io/date-poll/#invite=' || invite::text as invitation_url
from public.friend_poll_events where slug='year-end-2026';
