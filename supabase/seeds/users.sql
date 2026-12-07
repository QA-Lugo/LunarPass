-- Use environment-specific credentials if a production environment is created.
do $$
declare
  v_user_id uuid := '00000000-0000-4000-8000-000000000001'::uuid;
begin
  if not exists (
    select 1
    from auth.users
    where id = v_user_id
       or lower(email) = 'buzz@lunarpass.dev'
  ) then
    insert into auth.users (
      instance_id,
      id,
      aud,
      role,
      email,
      encrypted_password,
      email_confirmed_at,
      confirmation_token,
      recovery_token,
      email_change_token_new,
      email_change,
      raw_app_meta_data,
      raw_user_meta_data,
      is_super_admin,
      created_at,
      updated_at
    ) values (
      '00000000-0000-0000-0000-000000000000'::uuid,
      v_user_id,
      'authenticated',
      'authenticated',
      'buzz@lunarpass.dev',
      extensions.crypt('pwd123', extensions.gen_salt('bf')),
      now(),
      '',
      '',
      '',
      '',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{}'::jsonb,
      false,
      now(),
      now()
    );
  else
    select id
    into v_user_id
    from auth.users
    where id = v_user_id
       or lower(email) = 'buzz@lunarpass.dev'
    order by (id = v_user_id) desc
    limit 1;

    update auth.users
    set
      email = 'buzz@lunarpass.dev',
      encrypted_password = extensions.crypt('pwd123', extensions.gen_salt('bf')),
      email_confirmed_at = coalesce(email_confirmed_at, now()),
      raw_app_meta_data = '{"provider":"email","providers":["email"]}'::jsonb,
      updated_at = now()
    where id = v_user_id;
  end if;

  insert into auth.identities (
    id,
    provider_id,
    user_id,
    identity_data,
    provider,
    last_sign_in_at,
    created_at,
    updated_at
  ) values (
    '00000000-0000-4000-8000-000000000002'::uuid,
    v_user_id::text,
    v_user_id,
    jsonb_build_object(
      'sub', v_user_id::text,
      'email', 'buzz@lunarpass.dev',
      'email_verified', true,
      'phone_verified', false
    ),
    'email',
    now(),
    now(),
    now()
  )
  on conflict (provider_id, provider) do update
  set
    user_id = excluded.user_id,
    identity_data = excluded.identity_data,
    updated_at = now();

  insert into public.user_roles (user_id, role)
  values (v_user_id, 'mission-control')
  on conflict (user_id, role) do nothing;
end;
$$;
