-- Aplicar MANUALMENTE después de 202612070001. Ciclo de vida de recuperación:
-- sin reportes de abuso, chat de solo lectura tras la entrega, Prefectura visible
-- 60 días y fotos desvinculadas de publicaciones retiradas o devueltas.
begin;

-- 1. Reportes de abuso: nadie los revisaba. Bloquear sigue disponible.
drop function public.encuentralo_report_abuse(uuid,uuid,uuid,text);
drop table public.recovery_abuse_reports;

-- 2. Tras una devolución confirmada, ambos participantes conservan el chat en
-- solo lectura (enviar sigue exigiendo una conversación abierta). Si hubo
-- rechazo, cancelación, cierre o bloqueo, los mensajes dejan de ser visibles.
create function encuentralo_private.can_read_returned_chat(p_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.recovery_requests r where r.id=p_id
    and auth.uid() in (r.requester_id,r.finder_id)
    and r.status='closed' and r.close_reason='returned'
    and not exists(select 1 from public.recovery_blocks b where
      (b.blocker_id=r.finder_id and b.blocked_id=r.requester_id)
      or (b.blocker_id=r.requester_id and b.blocked_id=r.finder_id)))
$$;
revoke all on function encuentralo_private.can_read_returned_chat(uuid) from public,anon,authenticated;
grant execute on function encuentralo_private.can_read_returned_chat(uuid) to authenticated;

drop policy recovery_message_participants on public.recovery_messages;
create policy recovery_message_participants on public.recovery_messages for select to authenticated using (
  exists(select 1 from public.recovery_conversations c where c.id=conversation_id and (
    (c.closed_at is null and encuentralo_private.can_chat(c.request_id))
    or encuentralo_private.can_read_returned_chat(c.request_id))));

-- 3. Prefectura es un estado final: se registra cuándo se declaró la entrega y
-- el catálogo solo la muestra 60 días. Quien publicó la sigue viendo siempre.
alter table public.found_items add column prefecture_at timestamptz;
update public.found_items set prefecture_at = updated_at where custody = 'prefecture';
alter table public.found_items add constraint found_items_prefecture_at
  check ((custody = 'prefecture') = (prefecture_at is not null));

drop policy found_items_read on public.found_items;
create policy found_items_read on public.found_items for select to authenticated
  using (finder_id = (select auth.uid()) or (status = 'active' and (
    custody = 'student' or prefecture_at > now() - interval '60 days')));

-- 4. Una publicación retirada o devuelta ya no enlaza su foto; la app borra el
-- archivo (Storage no se borra desde SQL). Las anteriores se desvinculan aquí.
create or replace function public.encuentralo_guard_found_item()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if new.id is distinct from old.id or new.finder_id is distinct from old.finder_id
    or new.created_at is distinct from old.created_at then
    raise exception 'La identidad y autoría de la publicación son inmutables.' using errcode = '42501';
  end if;
  if current_user in ('authenticated','anon') then
    if old.status <> 'active' or new.status not in ('active','withdrawn') then
      raise exception 'El cliente no puede confirmar ni reactivar devoluciones.' using errcode = '42501';
    end if;
    if old.custody = 'prefecture' and new.custody <> 'prefecture' then
      raise exception 'Una entrega declarada a Prefectura no puede revertirse.' using errcode = '42501';
    end if;
  end if;
  -- La fecha de Prefectura la fija solo la BD, una vez.
  new.prefecture_at = case
    when old.custody <> 'prefecture' and new.custody = 'prefecture' then clock_timestamp()
    else old.prefecture_at end;
  if new.status <> 'active' then new.photo_path = null; end if;
  new.updated_at = clock_timestamp();
  return new;
end;
$$;

create function public.encuentralo_stamp_found_item()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  new.prefecture_at = case when new.custody = 'prefecture' then clock_timestamp() end;
  return new;
end;
$$;
revoke all on function public.encuentralo_stamp_found_item() from public, anon, authenticated;
create trigger encuentralo_found_item_created before insert on public.found_items
  for each row execute function public.encuentralo_stamp_found_item();

update public.found_items set photo_path = null
  where status <> 'active' and photo_path is not null;

commit;
