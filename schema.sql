-- Spacedrift portal: run once in Supabase > SQL Editor.
create table public.profiles(id uuid primary key references auth.users(id) on delete cascade, full_name text, role text not null default 'client' check (role in ('admin','staff','client')));
create table public.projects(id uuid primary key default gen_random_uuid(), name text not null, location text, client_id uuid references public.profiles(id), stage text not null default 'Brief' check (stage in ('Brief','Concept','Development','Delivery')), progress int not null default 0 check (progress between 0 and 100), created_at timestamptz default now());
create table public.project_staff(project_id uuid references public.projects(id) on delete cascade, staff_id uuid references public.profiles(id) on delete cascade, primary key(project_id,staff_id));
create table public.updates(id uuid primary key default gen_random_uuid(), project_id uuid not null references public.projects(id) on delete cascade, author_id uuid not null default auth.uid() references public.profiles(id), author_name text, note text, photos text[] not null default '{}', created_at timestamptz default now());
create index on public.updates(project_id, created_at desc);

create function public.is_admin() returns boolean language sql security definer stable set search_path=public as $$ select exists(select 1 from profiles where id=auth.uid() and role='admin') $$;
create function public.can_post(pid uuid) returns boolean language sql security definer stable set search_path=public as $$ select is_admin() or exists(select 1 from project_staff where project_id=pid and staff_id=auth.uid()) $$;
create function public.can_view(pid uuid) returns boolean language sql security definer stable set search_path=public as $$ select can_post(pid) or exists(select 1 from projects where id=pid and client_id=auth.uid()) $$;

create function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$ begin insert into profiles(id,full_name) values(new.id, coalesce(new.raw_user_meta_data->>'full_name', new.email)); return new; end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();
create function public.set_author() returns trigger language plpgsql security definer set search_path=public as $$ begin new.author_name := (select full_name from profiles where id=new.author_id); return new; end $$;
create trigger updates_author before insert on public.updates for each row execute function public.set_author();

alter table public.profiles enable row level security; alter table public.projects enable row level security; alter table public.project_staff enable row level security; alter table public.updates enable row level security;
create policy prof_read on public.profiles for select to authenticated using (id=auth.uid() or is_admin());
create policy prof_admin on public.profiles for all to authenticated using (is_admin()) with check (is_admin());
create policy proj_read on public.projects for select to authenticated using (can_view(id));
create policy proj_admin on public.projects for all to authenticated using (is_admin()) with check (is_admin());
create policy proj_staff_upd on public.projects for update to authenticated using (can_post(id)) with check (can_post(id));
revoke update on public.projects from authenticated; grant update(stage,progress) on public.projects to authenticated;
create policy ps_read on public.project_staff for select to authenticated using (staff_id=auth.uid() or is_admin());
create policy ps_admin on public.project_staff for all to authenticated using (is_admin()) with check (is_admin());
create policy upd_read on public.updates for select to authenticated using (can_view(project_id));
create policy upd_post on public.updates for insert to authenticated with check (can_post(project_id) and author_id=auth.uid());
create policy upd_del on public.updates for delete to authenticated using (is_admin() or author_id=auth.uid());

insert into storage.buckets(id,name,public) values('progress','progress',false) on conflict do nothing;
create policy ph_read on storage.objects for select to authenticated using (bucket_id='progress' and can_view(split_part(name,'/',1)::uuid));
create policy ph_post on storage.objects for insert to authenticated with check (bucket_id='progress' and can_post(split_part(name,'/',1)::uuid));

-- AFTER inviting yourself (Authentication > Users > Invite), make yourself admin:
--   update profiles set role='admin' where id=(select id from auth.users where email='YOUR EMAIL');
-- Staff: set role='staff'. Create a project and assign people (Table Editor or SQL):
--   insert into projects(name,location,client_id) values('Living room','Port Harcourt','<client profile id>');
--   insert into project_staff values('<project id>','<staff profile id>');
