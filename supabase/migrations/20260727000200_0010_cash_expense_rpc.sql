CREATE OR REPLACE FUNCTION public.cash_expense_total(p_start timestamptz, p_end timestamptz)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant_id uuid := public.resolve_tenant_id();
  v_role text := public.my_role_for(public.resolve_tenant_id());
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

GRANT EXECUTE ON FUNCTION public.cash_expense_total(timestamptz, timestamptz) TO authenticated;
