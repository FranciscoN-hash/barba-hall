-- Security and integrity hardening for sales and financial records.

ALTER TABLE public.transactions
  DROP CONSTRAINT IF EXISTS transactions_amount_positive,
  ADD CONSTRAINT transactions_amount_positive CHECK (amount > 0);

ALTER TABLE public.sales
  DROP CONSTRAINT IF EXISTS sales_discount_nonnegative,
  DROP CONSTRAINT IF EXISTS sales_totals_valid,
  ADD CONSTRAINT sales_discount_nonnegative CHECK (discount >= 0),
  ADD CONSTRAINT sales_totals_valid CHECK (subtotal >= 0 AND total >= 0 AND total <= subtotal);

ALTER TABLE public.sale_items
  DROP CONSTRAINT IF EXISTS sale_items_quantity_positive,
  DROP CONSTRAINT IF EXISTS sale_items_price_nonnegative,
  ADD CONSTRAINT sale_items_quantity_positive CHECK (quantity > 0),
  ADD CONSTRAINT sale_items_price_nonnegative CHECK (unit_price >= 0);

ALTER TABLE public.products
  DROP CONSTRAINT IF EXISTS products_stock_nonnegative,
  ADD CONSTRAINT products_stock_nonnegative CHECK (stock >= 0);

ALTER TABLE public.cash_sessions
  DROP CONSTRAINT IF EXISTS cash_sessions_opening_nonnegative,
  ADD CONSTRAINT cash_sessions_opening_nonnegative CHECK (opening_amount >= 0);

-- Transactions are confidential to owner/managers.
DROP POLICY IF EXISTS "tenant_select_transactions" ON public.transactions;
CREATE POLICY "tenant_select_transactions" ON public.transactions
  FOR SELECT TO authenticated
  USING (public.can_manage(user_id));

-- Sales and sale items remain operational for the whole tenant, but
-- only owner/managers may alter financial or catalog records.
DROP POLICY IF EXISTS "tenant_update_sales" ON public.sales;
CREATE POLICY "tenant_update_sales" ON public.sales
  FOR UPDATE TO authenticated
  USING (public.can_manage(user_id))
  WITH CHECK (public.can_manage(user_id));

DROP POLICY IF EXISTS "tenant_update_sale_items" ON public.sale_items;
CREATE POLICY "tenant_update_sale_items" ON public.sale_items
  FOR UPDATE TO authenticated
  USING (public.can_manage(user_id))
  WITH CHECK (public.can_manage(user_id));

CREATE OR REPLACE FUNCTION public.create_sale(
  p_customer_id uuid,
  p_items jsonb,
  p_discount numeric,
  p_payment_method text,
  p_installments integer
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant_id uuid := public.resolve_tenant_id();
  v_sale_id uuid := gen_random_uuid();
  v_subtotal numeric(10,2) := 0;
  v_total numeric(10,2);
  v_item jsonb;
  v_item_type text;
  v_ref_id uuid;
  v_quantity integer;
  v_unit_price numeric(10,2);
  v_name text;
  v_barber_id uuid;
  v_stock integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Autenticacao necessaria';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Venda sem itens';
  END IF;
  IF p_discount IS NULL OR p_discount < 0 THEN
    RAISE EXCEPTION 'Desconto invalido';
  END IF;
  IF p_payment_method NOT IN ('cash','pix','credit','debit') THEN
    RAISE EXCEPTION 'Forma de pagamento invalida';
  END IF;
  IF p_installments IS NULL OR p_installments < 1 OR p_installments > 12 THEN
    RAISE EXCEPTION 'Numero de parcelas invalido';
  END IF;
  IF p_customer_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.customers c
    WHERE c.id = p_customer_id AND c.user_id = v_tenant_id
  ) THEN
    RAISE EXCEPTION 'Cliente invalido';
  END IF;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_item_type := v_item->>'item_type';
    v_ref_id := NULLIF(v_item->>'ref_id', '')::uuid;
    v_quantity := (v_item->>'quantity')::integer;
    v_barber_id := NULLIF(v_item->>'barber_id', '')::uuid;

    IF v_quantity IS NULL OR v_quantity <= 0 THEN
      RAISE EXCEPTION 'Quantidade invalida';
    END IF;

    IF v_barber_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.barbers b
      WHERE b.id = v_barber_id AND b.user_id = v_tenant_id
    ) THEN
      RAISE EXCEPTION 'Barbeiro invalido';
    END IF;

    IF v_item_type = 'service' THEN
      SELECT s.price, s.name
        INTO v_unit_price, v_name
      FROM public.services s
      WHERE s.id = v_ref_id AND s.user_id = v_tenant_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Servico invalido';
      END IF;
    ELSIF v_item_type = 'product' THEN
      SELECT p.sale_price, p.name, p.stock
        INTO v_unit_price, v_name, v_stock
      FROM public.products p
      WHERE p.id = v_ref_id AND p.user_id = v_tenant_id
      FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto invalido';
      END IF;
      IF v_stock < v_quantity THEN
        RAISE EXCEPTION 'Estoque insuficiente';
      END IF;
    ELSE
      RAISE EXCEPTION 'Tipo de item invalido';
    END IF;

    v_subtotal := v_subtotal + v_unit_price * v_quantity;
  END LOOP;

  IF p_discount > v_subtotal THEN
    RAISE EXCEPTION 'Desconto maior que o subtotal';
  END IF;
  v_total := v_subtotal - p_discount;

  INSERT INTO public.sales (
    id, customer_id, cashier_id, subtotal, discount, total,
    payment_method, installments, status, created_at
  ) VALUES (
    v_sale_id, p_customer_id, auth.uid(), v_subtotal, p_discount, v_total,
    p_payment_method, p_installments, 'completed', now()
  );

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_item_type := v_item->>'item_type';
    v_ref_id := NULLIF(v_item->>'ref_id', '')::uuid;
    v_quantity := (v_item->>'quantity')::integer;
    v_barber_id := NULLIF(v_item->>'barber_id', '')::uuid;

    IF v_item_type = 'service' THEN
      SELECT s.price, s.name INTO v_unit_price, v_name
      FROM public.services s
      WHERE s.id = v_ref_id AND s.user_id = v_tenant_id;
    ELSE
      SELECT p.sale_price, p.name INTO v_unit_price, v_name
      FROM public.products p
      WHERE p.id = v_ref_id AND p.user_id = v_tenant_id;
    END IF;

    INSERT INTO public.sale_items (
      sale_id, item_type, ref_id, name, unit_price, quantity, barber_id, created_at
    ) VALUES (
      v_sale_id, v_item_type, v_ref_id, v_name, v_unit_price, v_quantity, v_barber_id, now()
    );

    IF v_item_type = 'product' THEN
      UPDATE public.products
      SET stock = stock - v_quantity
      WHERE id = v_ref_id AND user_id = v_tenant_id;

      INSERT INTO public.product_movements (product_id, type, quantity, reason)
      VALUES (v_ref_id, 'out', v_quantity, 'Venda PDV');
    END IF;
  END LOOP;

  INSERT INTO public.transactions (
    type, category, description, amount, payment_method,
    paid, paid_at, reference_id, reference_type, created_at
  ) VALUES (
    'revenue', 'Vendas', 'Venda PDV #' || left(v_sale_id::text, 8), v_total, p_payment_method,
    true, now(), v_sale_id, 'sale', now()
  );

  RETURN v_sale_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_sale(uuid, jsonb, numeric, text, integer) TO authenticated;
