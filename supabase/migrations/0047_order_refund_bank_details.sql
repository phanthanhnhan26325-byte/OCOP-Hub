alter table public.order_service_requests
  add column if not exists refund_details_submitted_at timestamptz;

create table public.order_refund_details (
  request_id uuid primary key references public.order_service_requests(id) on delete cascade,
  customer_id uuid not null references public.users(id) on delete restrict,
  bank_name text not null,
  account_holder text not null,
  account_number text not null,
  contact_phone text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint order_refund_details_bank_name_valid check (length(trim(bank_name)) between 2 and 120),
  constraint order_refund_details_account_holder_valid check (length(trim(account_holder)) between 2 and 120),
  constraint order_refund_details_account_number_valid check (account_number ~ '^[0-9 -]{4,34}$'),
  constraint order_refund_details_contact_phone_valid check (
    length(regexp_replace(contact_phone, '[^0-9]', '', 'g')) between 8 and 15
  )
);

alter table public.order_refund_details enable row level security;
revoke all on public.order_refund_details from public, anon, authenticated;
grant select on public.order_refund_details to authenticated;
create policy order_refund_details_admin_select
  on public.order_refund_details for select to authenticated
  using (public.is_admin());

create or replace function public.save_order_refund_details(
  p_customer uuid,
  p_order uuid,
  p_request uuid,
  p_bank_name text,
  p_account_holder text,
  p_account_number text,
  p_contact_phone text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.order_service_requests%rowtype;
  v_bank_name text := nullif(trim(coalesce(p_bank_name, '')), '');
  v_account_holder text := nullif(trim(coalesce(p_account_holder, '')), '');
  v_account_number text := nullif(trim(coalesce(p_account_number, '')), '');
  v_contact_phone text := nullif(trim(coalesce(p_contact_phone, '')), '');
begin
  if not exists (
    select 1 from public.user_roles where user_id = p_customer and role = 'CUSTOMER'
  ) then
    raise exception 'FORBIDDEN';
  end if;

  if length(coalesce(v_bank_name, '')) not between 2 and 120
     or length(coalesce(v_account_holder, '')) not between 2 and 120
     or coalesce(v_account_number, '') !~ '^[0-9 -]{4,34}$'
     or length(regexp_replace(coalesce(v_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15 then
    raise exception 'VALIDATION: thông tin tài khoản nhận hoàn tiền không hợp lệ';
  end if;

  select * into v_request
  from public.order_service_requests
  where id = p_request
    and order_id = p_order
    and customer_id = p_customer
  for update;
  if not found then
    raise exception 'REFUND_REQUEST_NOT_FOUND';
  end if;
  if v_request.refund_status not in ('PENDING', 'RESERVED')
     or (v_request.request_type = 'CANCELLATION' and v_request.status <> 'CANCELLED')
     or (v_request.request_type = 'RETURN' and v_request.status not in ('REQUESTED', 'APPROVED', 'RETURN_SENT', 'RETURN_RECEIVED')) then
    raise exception 'REFUND_REQUEST_INVALID';
  end if;

  insert into public.order_refund_details (
    request_id, customer_id, bank_name, account_holder, account_number, contact_phone
  )
  values (
    v_request.id, p_customer, v_bank_name, v_account_holder, v_account_number, v_contact_phone
  )
  on conflict (request_id) do update
  set bank_name = excluded.bank_name,
      account_holder = excluded.account_holder,
      account_number = excluded.account_number,
      contact_phone = excluded.contact_phone,
      updated_at = now();

  update public.order_service_requests
  set refund_details_submitted_at = now(), updated_at = now()
  where id = v_request.id;

  return jsonb_build_object('ok', true, 'requestId', v_request.id);
end;
$$;

create or replace function public.customer_update_order_with_refund_details(
  p_customer uuid,
  p_order uuid,
  p_action text,
  p_reason text,
  p_evidence_path text,
  p_contact_phone text,
  p_bank_name text,
  p_account_holder text,
  p_account_number text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_result jsonb;
  v_request_id uuid;
  v_refund_status text;
begin
  if p_action not in ('CANCEL', 'REQUEST_RETURN') then
    raise exception 'VALIDATION: thao tác đơn hàng không hợp lệ';
  end if;

  v_result := public.customer_update_order(
    p_customer, p_order, p_action, p_reason, p_evidence_path, p_contact_phone
  );

  if p_action = 'REQUEST_RETURN' then
    v_request_id := nullif(v_result->>'requestId', '')::uuid;
  else
    select id into v_request_id
    from public.order_service_requests
    where order_id = p_order
      and customer_id = p_customer
      and request_type = 'CANCELLATION'
      and status = 'CANCELLED'
    order by created_at desc
    limit 1;
  end if;

  if v_request_id is null then
    raise exception 'REFUND_REQUEST_NOT_FOUND';
  end if;
  select refund_status into v_refund_status
  from public.order_service_requests
  where id = v_request_id;

  if v_refund_status in ('PENDING', 'RESERVED') then
    perform public.save_order_refund_details(
      p_customer, p_order, v_request_id, p_bank_name, p_account_holder,
      p_account_number, p_contact_phone
    );
  end if;

  return v_result;
end;
$$;

revoke all on function public.save_order_refund_details(uuid, uuid, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.save_order_refund_details(uuid, uuid, uuid, text, text, text, text) to service_role;
revoke all on function public.customer_update_order_with_refund_details(uuid, uuid, text, text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.customer_update_order_with_refund_details(uuid, uuid, text, text, text, text, text, text, text) to service_role;

create or replace function public.notify_order_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  order_label text;
  notification_body text;
begin
  if tg_op = 'INSERT' then
    if new.order_level = 'PARENT' then
      insert into public.notifications (user_id, type, title, body, ref_type, ref_id)
      values (
        new.customer_id, 'order_placed', 'Đặt hàng thành công',
        'Đơn hàng ' || new.code || ' đã được tạo và đang chờ thanh toán.',
        'order', new.id
      );
      perform public.notify_admins(
        'order_placed', 'Có đơn hàng mới',
        'Đơn hàng ' || new.code || ' vừa được tạo.', 'order', new.id
      );
    elsif new.order_level = 'CHILD' then
      insert into public.notifications (user_id, type, title, body, ref_type, ref_id)
      values (
        new.partner_id, 'order_new', 'Có đơn hàng mới',
        'Bạn có đơn hàng mới ' || new.code || ' cần xử lý.',
        'partner_order', new.id
      );
    end if;
    return new;
  end if;

  if new.status is distinct from old.status then
    order_label := 'Đơn hàng ' || new.code;
    notification_body := case
      when new.status = 'REJECTED_BY_PARTNER' then
        order_label || ' bị doanh nghiệp từ chối. Vui lòng mở chi tiết đơn hàng và điền thông tin tài khoản nhận hoàn tiền để quản trị viên xử lý.'
      else
        order_label || ' được cập nhật trạng thái: ' || new.status || '.'
    end;

    if new.order_level = 'PARENT' then
      insert into public.notifications (user_id, type, title, body, ref_type, ref_id)
      values (new.customer_id, 'order_status', 'Cập nhật đơn hàng', notification_body, 'order', new.id);
    elsif new.order_level = 'CHILD' then
      insert into public.notifications (user_id, type, title, body, ref_type, ref_id)
      values (
        new.customer_id, 'order_status', 'Cập nhật đơn hàng', notification_body,
        'order', coalesce(new.parent_order_id, new.id)
      );
    end if;
  end if;
  return new;
end;
$$;
