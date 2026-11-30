-- Ejecutar en una base de ensayo con la migración aplicada y con un rol
-- administrador capaz de crear cuentas de prueba y asumir roles de cliente.
begin;

insert into auth.users (id) values
    ('c0000000-0000-4000-8000-000000000001'),
    ('c0000000-0000-4000-8000-000000000002');

set local role anon;
do $$
begin
    if has_table_privilege(current_user, 'public.player_progress_zero', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE') then
        raise exception 'anon tiene permisos sobre el progreso';
    end if;
    begin
        perform * from public.player_progress_zero;
        raise exception 'anon pudo consultar';
    exception when insufficient_privilege then null;
    end;
end;
$$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c0000000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claims', '{"sub":"c0000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

do $$
declare
    usuario uuid := auth.uid();
    otro uuid := 'c0000000-0000-4000-8000-000000000002';
    progreso public.player_progress_zero%rowtype;
begin
    if has_table_privilege(current_user, 'public.player_progress_zero', 'DELETE, TRUNCATE, REFERENCES, TRIGGER') then
        raise exception 'Permisos adicionales para authenticated';
    end if;
    begin
        insert into public.player_progress_zero (user_id) values (otro);
        raise exception 'Se permitió INSERT ajeno';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.player_progress_zero (user_id, revision) values (usuario, 9);
        raise exception 'Se permitió revisión inicial distinta de cero';
    exception when check_violation then null;
    end;
    insert into public.player_progress_zero (user_id, created_at, updated_at)
        values (usuario, '2000-01-01 UTC', '2000-01-01 UTC') returning * into strict progreso;
    if progreso.credits <> 0 or progreso.revision <> 0 or progreso.schema_version <> 1
        or progreso.current_milestone_id <> 'PRIMEROS_PASOS' or progreso.sector_size <> 3
        or progreso.unlocked_astronauts <> '[1]' or progreso.unlocked_stations <> '["MESON_PATAS"]'
        or progreso.completed_milestones <> '[]' or progreso.unlocked_blocks <> '[]'
        or progreso.hardware_upgrades <> '[]' or progreso.checkpoint_state <> '{}'
        or progreso.created_at <> statement_timestamp() or progreso.updated_at <> statement_timestamp() then
        raise exception 'Valores iniciales inválidos';
    end if;
    begin
        insert into public.player_progress_zero (user_id) values (usuario);
        raise exception 'Se permitió duplicar jugador';
    exception when unique_violation then null;
    end;
    begin
        update public.player_progress_zero set user_id = otro, revision = 1 where user_id = usuario;
        raise exception 'Se permitió transferir propiedad';
    exception when insufficient_privilege then null;
    end;
    begin
        update public.player_progress_zero set credits = -1, revision = 1 where user_id = usuario;
        raise exception 'Se permitieron créditos negativos';
    exception when check_violation then null;
    end;
    begin
        update public.player_progress_zero set completed_milestones = '[1]', revision = 1 where user_id = usuario;
        raise exception 'Se permitió un hito con índice numérico';
    exception when check_violation then null;
    end;
    begin
        update public.player_progress_zero set credits = 5 where user_id = usuario;
        raise exception 'Se permitió guardar sin revisión';
    exception when serialization_failure then null;
    end;
    update public.player_progress_zero set credits = 20, revision = 1,
        created_at = '2000-01-01 UTC', updated_at = '2000-01-01 UTC'
        where user_id = usuario and revision = 0 returning * into strict progreso;
    if progreso.credits <> 20 or progreso.revision <> 1 or progreso.updated_at <> statement_timestamp()
        or progreso.created_at <> statement_timestamp() then
        raise exception 'Guardado o timestamps inválidos';
    end if;
    update public.player_progress_zero set credits = 30, revision = 1
        where user_id = usuario and revision = 0;
    if found then
        raise exception 'Una segunda copia sobrescribió la revisión más nueva';
    end if;
    begin
        update public.player_progress_zero set credits = 30, revision = 1 where user_id = usuario;
        raise exception 'El trigger aceptó revisión obsoleta sin filtro';
    exception when serialization_failure then null;
    end;
    begin
        delete from public.player_progress_zero where user_id = usuario;
        raise exception 'Se permitió DELETE propio';
    exception when insufficient_privilege then null;
    end;
end;
$$;

select set_config('request.jwt.claim.sub', 'c0000000-0000-4000-8000-000000000002', true);
select set_config('request.jwt.claims', '{"sub":"c0000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
do $$
begin
    if exists (select from public.player_progress_zero) then
        raise exception 'B pudo leer el progreso de A';
    end if;
    update public.player_progress_zero set credits = 99, revision = 2
        where user_id = 'c0000000-0000-4000-8000-000000000001';
    if found then
        raise exception 'B pudo actualizar el progreso de A';
    end if;
    insert into public.player_progress_zero (user_id) values (auth.uid());
    if (select count(*) from public.player_progress_zero) <> 1 then
        raise exception 'B no está aislado en su propia fila';
    end if;
end;
$$;
reset role;

rollback;
