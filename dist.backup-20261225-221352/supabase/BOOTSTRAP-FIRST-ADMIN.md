# One-time first administrator bootstrap

This is a manual, privileged setup procedure for a newly created RISE project. It does not create a password, enable login, or make any portal production-ready. Run only after migrations `001` through `008` have been applied and reviewed on a dedicated development project. Use the final hosted production project only when the migration and RLS checks have passed.

1. A designated operator creates/invites the first administrator through Supabase Auth in the Dashboard. Public signup must remain disabled. Confirm the operator has verified the intended person and secure contact channel.
2. Copy that Auth user's UUID from the Dashboard. Never accept an arbitrary UUID from a browser or public form.
3. In the Dashboard SQL Editor, replace the single all-zero UUID literal below with the verified Auth UUID, review it, and execute as the trusted database operator. This SQL inserts the RISE profile and admin role only if the Auth user exists. It does not set a password or include personal details.

```sql
DO $$
DECLARE
  target_user_id UUID := '00000000-0000-0000-0000-000000000000';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = target_user_id) THEN
    RAISE EXCEPTION 'No Supabase Auth user exists for the supplied UUID';
  END IF;

  INSERT INTO public.users (id, email, status)
  SELECT id, email, 'active'
  FROM auth.users
  WHERE id = target_user_id
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.user_roles (user_id, role_id, granted_by)
  SELECT target_user_id, id, NULL
  FROM public.roles
  WHERE role_key = 'admin'
  ON CONFLICT (user_id, role_id) DO NOTHING;
END
$$;
```

4. Verify the profile and role in the Dashboard without changing Auth IDs. Then confirm login only after the real Auth and trusted API work is deployed; this SQL alone does not provide a login page or protected route.
5. Remove or restrict any temporary SQL Editor/operator access under the organisation's normal access controls. Record who authorised the bootstrap and when in the operational audit process.

For later accounts in this pilot, an authorised admin provisions or invites the Auth account in Supabase Dashboard with public signup disabled, then links the exact Auth UUID through the admin portal. The browser never calls the Supabase Admin API. Do not expose a public role assignment endpoint or enable public teacher/admin registration. A future automated invitation endpoint would require a separately reviewed server-side deployment and audit operation.
