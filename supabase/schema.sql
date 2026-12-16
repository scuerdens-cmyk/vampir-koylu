-- Vampir Köylü MVP schema. Run once in Supabase SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.vk_rooms (
 id uuid primary key default gen_random_uuid(),
 code text unique not null,
 host_id uuid not null references auth.users(id) on delete cascade,
 status text not null default 'lobby' check(status in ('lobby','active','finished')),
 phase text not null default 'lobby' check(phase in ('lobby','night','day')),
 round int not null default 0,
 phase_ends_at timestamptz,
 winner text,
 created_at timestamptz not null default now()
);
create table if not exists public.vk_players (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.vk_rooms(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 nickname text not null,
 role text,
 alive boolean not null default true,
 is_host boolean not null default false,
 joined_at timestamptz not null default now(),
 unique(room_id,user_id)
);
create table if not exists public.vk_actions (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.vk_rooms(id) on delete cascade,
 actor_id uuid not null references auth.users(id) on delete cascade,
 target_player_id uuid references public.vk_players(id) on delete cascade,
 action text not null check(action in ('kill','protect','investigate','vote','witch_save','witch_poison','hunter_shot')),
 round int not null,
 created_at timestamptz not null default now(),
 unique(room_id,actor_id,action,round)
);
create table if not exists public.vk_logs (
 id bigint generated always as identity primary key,
 room_id uuid not null references public.vk_rooms(id) on delete cascade,
 body text not null,
 created_at timestamptz not null default now()
);
alter table public.vk_rooms enable row level security;
alter table public.vk_players enable row level security;
alter table public.vk_actions enable row level security;
alter table public.vk_logs enable row level security;
-- All game reads/writes go through SECURITY DEFINER RPCs; no direct table access.
revoke all on public.vk_rooms,public.vk_players,public.vk_actions,public.vk_logs from anon,authenticated;

create or replace function public.vk_code() returns text language sql volatile as $$
 select upper(substr(encode(gen_random_bytes(6),'hex'),1,6));
$$;

create or replace function public.create_room(p_nickname text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); c text; r public.vk_rooms; p public.vk_players;
begin
 if u is null then raise exception 'Önce giriş yapmalısın.'; end if;
 if length(trim(p_nickname))<2 or length(p_nickname)>18 then raise exception 'Kullanıcı adı 2-18 karakter olmalı.'; end if;
 c:=public.vk_code();
 while exists(select 1 from vk_rooms where code=c) loop c:=public.vk_code(); end loop;
 insert into vk_rooms(code,host_id) values(c,u) returning * into r;
 insert into vk_players(room_id,user_id,nickname,is_host) values(r.id,u,trim(p_nickname),true) returning * into p;
 return jsonb_build_object('code',c);
end $$;

create or replace function public.join_room(p_code text,p_nickname text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; n int;
begin
 if u is null then raise exception 'Önce giriş yapmalısın.'; end if;
 select * into r from vk_rooms where code=upper(trim(p_code)) for update;
 if not found then raise exception 'Bu oda bulunamadı.'; end if;
 if r.status<>'lobby' then raise exception 'Oyun başlamış; yeni oyuncu alınmıyor.'; end if;
 if exists(select 1 from vk_players where room_id=r.id and user_id=u) then return jsonb_build_object('code',r.code); end if;
 select count(*) into n from vk_players where room_id=r.id;
 if n>=12 then raise exception 'Oda dolu.'; end if;
 if length(trim(p_nickname))<2 or length(p_nickname)>18 then raise exception 'Kullanıcı adı 2-18 karakter olmalı.'; end if;
 insert into vk_players(room_id,user_id,nickname) values(r.id,u,trim(p_nickname));
 return jsonb_build_object('code',r.code);
end $$;

create or replace function public.start_game(p_code text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; n int; roles text[]; i int:=0; p record;
begin
 select * into r from vk_rooms where code=upper(trim(p_code)) for update;
 if not found or r.host_id<>u then raise exception 'Yalnızca oda kurucusu başlatabilir.'; end if;
 if r.status<>'lobby' then raise exception 'Oyun zaten başlamış.'; end if;
 select count(*) into n from vk_players where room_id=r.id;
 if n<8 or n>12 then raise exception 'Oyun 8-12 oyuncuyla başlar.'; end if;
 -- Extended role distribution: 2 vampires at 8-9, 3 at 10-12.
 roles:=array['vampire','vampire','detective','doctor','witch','hunter'];
 if n>=10 then roles:=array_append(roles,'vampire'); end if;
 while array_length(roles,1)<n loop roles:=array_append(roles,'villager'); end loop;
 for p in select id from vk_players where room_id=r.id order by random() loop
   i:=i+1; update vk_players set role=roles[i],alive=true where id=p.id;
 end loop;
 update vk_rooms set status='active',phase='night',round=1,phase_ends_at=now()+interval '90 seconds' where id=r.id;
 insert into vk_logs(room_id,body) values(r.id,'Gece çöktü. Herkes rolünü gizli tutmalı.');
 return jsonb_build_object('ok',true);
end $$;

create or replace function public.get_room_state(p_code text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; me vk_players; pl jsonb; lg jsonb; myrole text;
begin
 select * into r from vk_rooms where code=upper(trim(p_code));
 if not found then raise exception 'Oda bulunamadı.'; end if;
 select * into me from vk_players where room_id=r.id and user_id=u;
 if not found then raise exception 'Bu odanın oyuncusu değilsin.'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'nickname',nickname,'alive',alive,'is_host',is_host) order by joined_at),'[]'::jsonb) into pl from vk_players where room_id=r.id;
 select coalesce(jsonb_agg(body order by id desc),'[]'::jsonb) into lg from (select id,body from vk_logs where room_id=r.id order by id desc limit 12) x;
 return jsonb_build_object('room',to_jsonb(r),'players',pl,'me',jsonb_build_object('id',me.id,'nickname',me.nickname,'alive',me.alive,'is_host',me.is_host),'my_role',me.role,'log',lg,'winner',r.winner);
end $$;

create or replace function public.night_action(p_code text,p_target uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; me vk_players; target vk_players; act text;
begin
 select * into r from vk_rooms where code=upper(trim(p_code)) for update;
 select * into me from vk_players where room_id=r.id and user_id=u;
 select * into target from vk_players where id=p_target and room_id=r.id;
 if r.status<>'active' or r.phase<>'night' then raise exception 'Şu an gece aşaması değil.'; end if;
 if me.role is null or not me.alive or not target.alive or target.id=me.id then raise exception 'Geçersiz hedef.'; end if;
 act:=case me.role when 'vampire' then 'kill' when 'doctor' then 'protect' when 'detective' then 'investigate' when 'witch' then 'witch_save' else null end;
 if act is null then raise exception 'Rolün bu gece özel hamle yapamıyor.'; end if;
 if act='kill' and target.role='vampire' then raise exception 'Kendi takımından birini seçemezsin.'; end if;
 insert into vk_actions(room_id,actor_id,target_player_id,action,round) values(r.id,u,target.id,act,r.round)
 on conflict(room_id,actor_id,action,round) do update set target_player_id=excluded.target_player_id;
 if act='investigate' then return jsonb_build_object('result',case when target.role='vampire' then 'vampire' else 'not_vampire' end); end if;
 return jsonb_build_object('ok',true);
end $$;

create or replace function public.cast_vote(p_code text,p_target uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; me vk_players; target vk_players;
begin
 select * into r from vk_rooms where code=upper(trim(p_code)) for update;
 select * into me from vk_players where room_id=r.id and user_id=u;
 select * into target from vk_players where id=p_target and room_id=r.id;
 if r.status<>'active' or r.phase<>'day' then raise exception 'Şu an oylama zamanı değil.'; end if;
 if not me.alive or not target.alive or target.id=me.id then raise exception 'Geçersiz hedef.'; end if;
 insert into vk_actions(room_id,actor_id,target_player_id,action,round) values(r.id,u,target.id,'vote',r.round)
 on conflict(room_id,actor_id,action,round) do update set target_player_id=excluded.target_player_id;
 return jsonb_build_object('ok',true);
end $$;

create or replace function public.advance_phase(p_code text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare u uuid:=auth.uid(); r vk_rooms; victim uuid; saved uuid; votes uuid; top_count int; alive_v int; alive_o int;
begin
 select * into r from vk_rooms where code=upper(trim(p_code)) for update;
 if r.host_id<>u then raise exception 'Aşamayı yalnızca oda kurucusu ilerletebilir.'; end if;
 if r.status<>'active' or r.phase_ends_at>now() then raise exception 'Aşama süresi henüz dolmadı.'; end if;
 if r.phase='night' then
   select target_player_id into victim from vk_actions where room_id=r.id and round=r.round and action='kill' limit 1;
   select target_player_id into saved from vk_actions where room_id=r.id and round=r.round and action in ('protect','witch_save') limit 1;
   if victim is not null and victim<>saved then update vk_players set alive=false where id=victim; insert into vk_logs(room_id,body) select r.id,nickname||' gece hayatını kaybetti.' from vk_players where id=victim;
   else insert into vk_logs(room_id,body) values(r.id,'Bu gece köyden kimse eksilmedi.'); end if;
   update vk_rooms set phase='day',phase_ends_at=now()+interval '180 seconds' where id=r.id;
 else
   select target_player_id into votes from vk_actions where room_id=r.id and round=r.round and action='vote' group by target_player_id order by count(*) desc limit 1;
   if votes is not null then update vk_players set alive=false where id=votes; insert into vk_logs(room_id,body) select r.id,nickname||' oylamayla köyden atıldı.' from vk_players where id=votes; end if;
   select count(*) into alive_v from vk_players where room_id=r.id and alive and role='vampire';
   select count(*) into alive_o from vk_players where room_id=r.id and alive and role<>'vampire';
   if alive_v=0 then update vk_rooms set status='finished',winner='Köylüler' where id=r.id;
   elsif alive_v>=alive_o then update vk_rooms set status='finished',winner='Vampirler' where id=r.id;
   else update vk_rooms set phase='night',round=round+1,phase_ends_at=now()+interval '90 seconds' where id=r.id; end if;
   if exists(select 1 from vk_rooms where id=r.id and status='active') then insert into vk_logs(room_id,body) values(r.id,'Yeni gece başladı.'); end if;
 end if;
 return jsonb_build_object('ok',true);
end $$;

create or replace function public.list_public_rooms() returns jsonb
language plpgsql security definer set search_path=public as $$
begin
 return coalesce((select jsonb_agg(jsonb_build_object('code',r.code,'players',(select count(*) from vk_players p where p.room_id=r.id))) from vk_rooms r where r.status='lobby'),'[]'::jsonb);
end $$;

grant execute on function public.create_room(text),public.join_room(text,text),public.start_game(text),public.get_room_state(text),public.night_action(text,uuid),public.cast_vote(text,uuid),public.advance_phase(text),public.list_public_rooms() to authenticated;
