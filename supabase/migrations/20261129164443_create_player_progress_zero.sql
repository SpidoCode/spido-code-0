begin;

create table public.player_progress_zero (
    user_id uuid primary key references auth.users (id) on delete cascade,
    credits integer not null default 0 check (credits >= 0),
    current_milestone_id text not null default 'PRIMEROS_PASOS'
        check (current_milestone_id ~ '^[A-Z][A-Z0-9_]{0,63}$'),
    completed_milestones jsonb not null default '[]'
        check (jsonb_typeof(completed_milestones) = 'array'
            and not jsonb_path_exists(completed_milestones, '$[*] ? (@.type() != "string")')),
    unlocked_blocks jsonb not null default '[]'
        check (jsonb_typeof(unlocked_blocks) = 'array'
            and not jsonb_path_exists(unlocked_blocks, '$[*] ? (@.type() != "string")')),
    unlocked_astronauts jsonb not null default '[1]'
        check (jsonb_typeof(unlocked_astronauts) = 'array'
            and unlocked_astronauts @> '[1]'
            and '[1,2,3,4,5]'::jsonb @> unlocked_astronauts),
    unlocked_stations jsonb not null default '["MESON_PATAS"]'
        check (jsonb_typeof(unlocked_stations) = 'array'
            and unlocked_stations @> '["MESON_PATAS"]'
            and not jsonb_path_exists(unlocked_stations, '$[*] ? (@.type() != "string")')),
    hardware_upgrades jsonb not null default '[]'
        check (jsonb_typeof(hardware_upgrades) = 'array'
            and not jsonb_path_exists(hardware_upgrades, '$[*] ? (@.type() != "string")')),
    sector_size integer not null default 3 check (sector_size in (3, 5, 7)),
    checkpoint_state jsonb not null default '{}'
        check (jsonb_typeof(checkpoint_state) = 'object'),
    schema_version integer not null default 1 check (schema_version = 1),
    revision bigint not null default 0 check (revision >= 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

alter table public.player_progress_zero enable row level security;
revoke all on table public.player_progress_zero from public, anon, authenticated, service_role;
grant select, insert, update on table public.player_progress_zero to authenticated;

create policy player_progress_zero_select_own on public.player_progress_zero
    for select to authenticated using ((select auth.uid()) = user_id);
create policy player_progress_zero_insert_own on public.player_progress_zero
    for insert to authenticated with check ((select auth.uid()) = user_id);
create policy player_progress_zero_update_own on public.player_progress_zero
    for update to authenticated using ((select auth.uid()) = user_id)
    with check ((select auth.uid()) = user_id);

create function public.enforce_player_progress_zero_revision()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
    if tg_op = 'INSERT' then
        if new.revision is distinct from 0 then
            raise exception 'Initial progress revision must be zero' using errcode = '23514';
        end if;
        new.created_at := statement_timestamp();
    else
        if new.revision is distinct from old.revision + 1 then
            raise exception 'Progress revision conflict' using errcode = '40001';
        end if;
        new.created_at := old.created_at;
    end if;
    new.updated_at := statement_timestamp();
    return new;
end;
$$;

revoke all on function public.enforce_player_progress_zero_revision()
    from public, anon, authenticated, service_role;

create trigger player_progress_zero_revision
    before insert or update on public.player_progress_zero
    for each row execute function public.enforce_player_progress_zero_revision();

commit;
