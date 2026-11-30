-- A coller dans Supabase > SQL Editor > Run (une seule fois)
create table if not exists public.passages (
  id            bigint generated always as identity primary key,
  detected_at   timestamptz not null default now(),
  message       text,
  face_detected boolean not null default false,
  snapshot_path text
);

-- RLS active sans policy publique : seule la cle Secret (ton serveur) peut ecrire/lire
alter table public.passages enable row level security;

-- Droits d'ecriture pour la cle Secret (role service_role)
grant usage on schema public to service_role;
grant all on table public.passages to service_role;
grant usage, select on all sequences in schema public to service_role;

-- Bucket prive pour les photos
insert into storage.buckets (id, name, public)
values ('snapshots', 'snapshots', false)
on conflict (id) do nothing;

notify pgrst, 'reload schema';
