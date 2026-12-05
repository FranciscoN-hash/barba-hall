DROP POLICY IF EXISTS "tenant_update_cash_sessions" ON public.cash_sessions;
DROP POLICY IF EXISTS "update_own_cash_sessions" ON public.cash_sessions;

CREATE OR REPLACE FUNCTION public.close_cash_session(
  p_session_id uuid,
  p_closing_amount numeric
)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tenant_id uuid;
  v_role text;
  v_opening_amount numeric(10,2);
  v_opened_at timestamptz;
  v_cash_sales numeric(10,2);
  v_cash_expenses numeric(10,2);
  v_expected_amount numeric(10,2);
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Autenticacao necessaria';
  END IF;
  IF p_closing_amount IS NULL OR p_closing_amount < 0 THEN
    RAISE EXCEPTION 'Valor de fechamento invalido';
  END IF;

  v_tenant_id := public.resolve_tenant_id();
  v_role := public.my_role_for(v_tenant_id);
  IF v_role IS NULL OR v_role NOT IN ('owner', 'manager', 'cashier') THEN
    RAISE EXCEPTION 'Acesso negado';
  END IF;

  SELECT opening_amount, opened_at
  INTO v_opening_amount, v_opened_at
  FROM public.cash_sessions
  WHERE id = p_session_id
    AND user_id = v_tenant_id
    AND status = 'open'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sessao de caixa aberta nao encontrada';
  END IF;

  SELECT COALESCE(SUM(total), 0)
  INTO v_cash_sales
  FROM public.sales
  WHERE user_id = v_tenant_id
    AND payment_method = 'cash'
    AND status = 'completed'
    AND created_at >= v_opened_at
    AND created_at <= now();

  SELECT COALESCE(SUM(amount), 0)
  INTO v_cash_expenses
  FROM public.transactions
  WHERE user_id = v_tenant_id
    AND type = 'expense'
    AND payment_method = 'cash'
    AND paid = true
    AND COALESCE(paid_at, created_at) >= v_opened_at
    AND COALESCE(paid_at, created_at) <= now();

  v_expected_amount := round(v_opening_amount + v_cash_sales - v_cash_expenses, 2);

  UPDATE public.cash_sessions
  SET closing_amount = round(p_closing_amount, 2),
      expected_amount = v_expected_amount,
      difference = round(p_closing_amount, 2) - v_expected_amount,
      status = 'closed',
      closed_at = now()
  WHERE id = p_session_id
    AND user_id = v_tenant_id;

  RETURN v_expected_amount;
END;
$$;

REVOKE ALL ON FUNCTION public.close_cash_session(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.close_cash_session(uuid, numeric) TO authenticated;
