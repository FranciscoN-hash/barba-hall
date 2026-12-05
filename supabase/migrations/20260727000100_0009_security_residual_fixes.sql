-- Remove public access to PII in company settings. The login page receives
-- only name and logo through a dedicated public view.
DROP POLICY IF EXISTS "public_select_company_settings" ON public.company_settings;

DROP VIEW IF EXISTS public.public_company_branding;
CREATE VIEW public.public_company_branding AS
  SELECT name, logo_url
  FROM public.company_settings;

GRANT SELECT ON public.public_company_branding TO anon, authenticated;

-- Sales may only be created by the controlled create_sale RPC.
DROP POLICY IF EXISTS "tenant_insert_sales" ON public.sales;
DROP POLICY IF EXISTS "tenant_insert_sale_items" ON public.sale_items;
DROP POLICY IF EXISTS "insert_own_sales" ON public.sales;
DROP POLICY IF EXISTS "insert_own_sale_items" ON public.sale_items;

-- Product movements and sale items remain operational, but direct REST
-- modifications to completed sales are restricted to administrators.
DROP POLICY IF EXISTS "tenant_update_product_movements" ON public.product_movements;
CREATE POLICY "tenant_update_product_movements" ON public.product_movements
  FOR UPDATE TO authenticated
  USING (public.can_manage(user_id))
  WITH CHECK (public.can_manage(user_id));

-- Logo uploads, replacements and deletion are limited to owner/managers.
DROP POLICY IF EXISTS "owner_upload_company_logos" ON storage.objects;
CREATE POLICY "owner_upload_company_logos" ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'company-logos'
    AND (storage.foldername(name))[1] = public.resolve_tenant_id()::text
    AND public.can_manage(public.resolve_tenant_id())
  );

DROP POLICY IF EXISTS "owner_update_company_logos" ON storage.objects;
CREATE POLICY "owner_update_company_logos" ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'company-logos'
    AND (storage.foldername(name))[1] = public.resolve_tenant_id()::text
    AND public.can_manage(public.resolve_tenant_id())
  )
  WITH CHECK (
    bucket_id = 'company-logos'
    AND (storage.foldername(name))[1] = public.resolve_tenant_id()::text
    AND public.can_manage(public.resolve_tenant_id())
  );

DROP POLICY IF EXISTS "owner_delete_company_logos" ON storage.objects;
CREATE POLICY "owner_delete_company_logos" ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'company-logos'
    AND (storage.foldername(name))[1] = public.resolve_tenant_id()::text
    AND public.can_manage(public.resolve_tenant_id())
  );
