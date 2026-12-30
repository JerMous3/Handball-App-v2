-- Creates a new signup code, keeps it in Supabase Vault and switches the old
-- one off. Run in the Supabase SQL editor. Run it again whenever you want a
-- new code. The code is never written in this file.
--
-- FIRST TIME: run this file, then run access-request-email-notify.sql so the
-- welcome email reads the code from the Vault.
--
-- Existing accounts keep working: their login limit is stored on the account.

do $$
declare
  v_secret_id uuid;
  v_old       text;
  v_new       text := 'HT-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
begin
  select id, decrypted_secret
    into v_secret_id, v_old
    from vault.decrypted_secrets
   where name = 'signup_invite_code';

  -- Before the first run the email still hands out the code from the old file.
  v_old := coalesce(v_old, 'TEST-GROEP-2026');

  -- Same club, plan and limits as the old code, with the use counter at zero.
  insert into public.invite_codes
         (code, club_name, plan_type, max_uses, login_limit, expires_at, active, uses_count)
  select v_new, club_name, plan_type, max_uses, login_limit, expires_at, true, 0
    from public.invite_codes
   where upper(code) = upper(v_old)
   limit 1;

  if not found then
    raise exception 'Code % is not in invite_codes, so nothing was changed.', v_old;
  end if;

  update public.invite_codes
     set active = false, updated_at = now()
   where upper(code) = upper(v_old);

  if v_secret_id is null then
    perform vault.create_secret(v_new, 'signup_invite_code');
  else
    perform vault.update_secret(v_secret_id, v_new);
  end if;
end;
$$;

-- Shows the new code.
select decrypted_secret as new_signup_code
  from vault.decrypted_secrets
 where name = 'signup_invite_code';
