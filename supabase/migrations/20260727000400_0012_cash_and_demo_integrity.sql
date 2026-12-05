DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.cash_sessions
    WHERE status = 'open'
    GROUP BY user_id
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'Existem varios caixas abertos no mesmo tenant; reconcilie-os antes de aplicar esta migration';
  END IF;
END;
$$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_cash_sessions_one_open_per_tenant
  ON public.cash_sessions (user_id)
  WHERE status = 'open';

CREATE OR REPLACE FUNCTION public.create_demo_sale(
  p_customer_id uuid,
  p_items jsonb,
  p_discount numeric,
  p_payment_method text,
  p_installments integer,
  p_created_at timestamptz
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant_id uuid;
  v_sale_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Autenticacao necessaria';
  END IF;
  v_tenant_id := public.resolve_tenant_id();
  IF public.my_role_for(v_tenant_id) <> 'owner' THEN
    RAISE EXCEPTION 'Apenas o proprietario pode criar dados de demonstracao';
  END IF;
  IF p_created_at IS NULL OR p_created_at < now() - interval '14 days' OR p_created_at > now() THEN
    RAISE EXCEPTION 'Data de demonstracao fora do intervalo permitido';
  END IF;

  v_sale_id := public.create_sale(
    p_customer_id,
    p_items,
    p_discount,
    p_payment_method,
    p_installments
  );

  UPDATE public.sales
  SET created_at = p_created_at
  WHERE id = v_sale_id AND user_id = v_tenant_id;

  UPDATE public.sale_items
  SET created_at = p_created_at
  WHERE sale_id = v_sale_id AND user_id = v_tenant_id;

  UPDATE public.transactions
  SET created_at = p_created_at, paid_at = p_created_at
  WHERE reference_id = v_sale_id
    AND reference_type = 'sale'
    AND user_id = v_tenant_id;

  RETURN v_sale_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_demo_sale(uuid, jsonb, numeric, text, integer, timestamptz) TO authenticated;
