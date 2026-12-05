-- Apply after enabling email confirmations in Supabase Auth.
-- Invitation membership must never be granted to an unverified email.
CREATE TABLE IF NOT EXISTS public.invite_security_settings (
  id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  email_invite_claims_enabled boolean NOT NULL DEFAULT false
);

INSERT INTO public.invite_security_settings (id, email_invite_claims_enabled)
VALUES (1, false)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.invite_security_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.invite_security_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT, UPDATE ON public.invite_security_settings TO service_role;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_invite public.team_members;
  v_invites_enabled boolean := false;
BEGIN
  SELECT email_invite_claims_enabled
  INTO v_invites_enabled
  FROM public.invite_security_settings
  WHERE id = 1;

  IF v_invites_enabled AND NEW.email_confirmed_at IS NOT NULL THEN
    SELECT * INTO v_invite
    FROM public.team_members
    WHERE lower(email) = lower(NEW.email)
      AND status = 'invited'
    ORDER BY invited_at DESC
    LIMIT 1;
  END IF;

  IF v_invite.id IS NOT NULL THEN
    INSERT INTO public.profiles (id, full_name, role)
    VALUES (
      NEW.id,
      COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
      v_invite.role
    )
    ON CONFLICT (id) DO NOTHING;

    UPDATE public.team_members
    SET member_id = NEW.id, status = 'active', joined_at = now()
    WHERE id = v_invite.id;
  ELSE
    INSERT INTO public.profiles (id, full_name, role)
    VALUES (
      NEW.id,
      COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
      'owner'
    )
    ON CONFLICT (id) DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.accept_pending_invite()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_email text;
  v_invite public.team_members;
  v_invites_enabled boolean := false;
BEGIN
  SELECT email_invite_claims_enabled
  INTO v_invites_enabled
  FROM public.invite_security_settings
  WHERE id = 1;
  IF NOT v_invites_enabled THEN
    RETURN;
  END IF;

  SELECT email INTO v_email
  FROM auth.users
  WHERE id = auth.uid()
    AND email_confirmed_at IS NOT NULL;

  IF v_email IS NULL THEN
    RETURN;
  END IF;

  SELECT * INTO v_invite
  FROM public.team_members
  WHERE lower(email) = lower(v_email)
    AND status = 'invited'
  ORDER BY invited_at DESC
  LIMIT 1;

  IF v_invite.id IS NOT NULL THEN
    UPDATE public.team_members
    SET member_id = auth.uid(), status = 'active', joined_at = now()
    WHERE id = v_invite.id;

    UPDATE public.profiles
    SET role = v_invite.role
    WHERE id = auth.uid();
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.cash_expense_total(p_start timestamptz, p_end timestamptz)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant_id uuid;
  v_role text;
  v_session_opened_at timestamptz;
  v_end timestamptz;
  v_total numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Autenticacao necessaria';
  END IF;
  IF p_start IS NULL OR p_end IS NULL OR p_end < p_start THEN
    RAISE EXCEPTION 'Intervalo invalido';
  END IF;

  v_tenant_id := public.resolve_tenant_id();
  v_role := public.my_role_for(v_tenant_id);
  IF v_role NOT IN ('owner', 'manager', 'cashier') THEN
    RAISE EXCEPTION 'Acesso negado';
  END IF;

  v_end := LEAST(p_end, now());
  IF v_role = 'cashier' THEN
    SELECT MAX(opened_at)
    INTO v_session_opened_at
    FROM public.cash_sessions
    WHERE user_id = v_tenant_id AND status = 'open';

    IF v_session_opened_at IS NULL OR p_start < v_session_opened_at THEN
      RAISE EXCEPTION 'Apenas o caixa aberto pode ser consultado';
    END IF;
  END IF;

  SELECT COALESCE(SUM(amount), 0)
  INTO v_total
  FROM public.transactions
  WHERE user_id = v_tenant_id
    AND type = 'expense'
    AND payment_method = 'cash'
    AND paid = true
    AND COALESCE(paid_at, created_at) >= p_start
    AND COALESCE(paid_at, created_at) <= v_end;

  RETURN v_total;
END;
$$;

GRANT EXECUTE ON FUNCTION public.accept_pending_invite() TO authenticated;
GRANT EXECUTE ON FUNCTION public.cash_expense_total(timestamptz, timestamptz) TO authenticated;
