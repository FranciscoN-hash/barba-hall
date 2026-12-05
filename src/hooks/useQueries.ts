import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/lib/supabase';
import { getTenantId } from '@/lib/tenant';
import type { Barber, Customer, CustomerStatus, Service, Product, Appointment, Sale, Transaction, CashSession, AuditLog, TeamMember, UserRole, AppointmentStatus, PaymentMethod } from '@/types';

const uid = getTenantId;

function stale(ms: number) {
  return { staleTime: ms, refetchOnWindowFocus: false } as const;
}

// ---------------- Barbers ----------------
export function useBarbers() {
  return useQuery({
    queryKey: ['barbers'],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase.from('barbers').select('*').eq('user_id', id).order('name');
      if (error) throw error;
      return data as Barber[];
    },
    ...stale(60000),
  });
}

// ---------------- Services ----------------
export function useServices() {
  return useQuery({
    queryKey: ['services'],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase.from('services').select('*').eq('user_id', id).order('name');
      if (error) throw error;
      return data as Service[];
    },
    ...stale(60000),
  });
}

// ---------------- Products ----------------
export function useProducts() {
  return useQuery({
    queryKey: ['products'],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase.from('products').select('*').eq('user_id', id).order('name');
      if (error) throw error;
      return data as Product[];
    },
    ...stale(60000),
  });
}

// ---------------- Customers ----------------
export function useCustomers() {
  return useQuery({
    queryKey: ['customers'],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase.from('customers').select('*').eq('user_id', id).order('name');
      if (error) throw error;
      return data as Customer[];
    },
    ...stale(60000),
  });
}

export function useCustomer(id: string | undefined) {
  return useQuery({
    queryKey: ['customers', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.from('customers').select('*').eq('id', id).maybeSingle();
      if (error) throw error;
      return data as Customer | null;
    },
    ...stale(30000),
  });
}

export function useCreateCustomer() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (payload: {
      name: string;
      phone?: string;
      whatsapp?: string;
      email?: string;
      birth_date?: string;
      address?: string;
      status: CustomerStatus;
    }) => {
      const userId = await uid();
      const body = {
        ...payload,
        phone: payload.phone || null,
        whatsapp: payload.whatsapp || null,
        email: payload.email || null,
        birth_date: payload.birth_date || null,
        address: payload.address || null,
        user_id: userId,
      };
      const { data, error } = await supabase.from('customers').insert(body).select().maybeSingle();
      if (error) throw error;
      return data as Customer;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['customers'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

// ---------------- Appointments ----------------
export function useAppointmentsByRange(start: string, end: string) {
  return useQuery({
    queryKey: ['appointments', start, end],
    queryFn: async () => {
      const userId = await uid();
      const { data, error } = await supabase
        .from('appointments')
        .select('*, customer:customers(id,name,avatar_url,phone), barber:barbers(id,name,avatar_url), service:services(id,name,duration_min)')
        .eq('user_id', userId)
        .gte('start_at', start)
        .lte('start_at', end)
        .order('start_at');
      if (error) throw error;
      return data as Appointment[];
    },
    ...stale(30000),
  });
}

export function useUpsertAppointment() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (payload: Partial<Appointment> & { start_at: string; end_at: string }) => {
      const userId = await uid();
      const { id, ...rest } = payload as Record<string, unknown>;
      const body = { ...rest, user_id: userId };
      if (id) {
        const { data, error } = await supabase.from('appointments').update(body).eq('id', id).select().maybeSingle();
        if (error) throw error;
        return data;
      }
      const { data, error } = await supabase.from('appointments').insert(body).select().maybeSingle();
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['appointments'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

export function useDeleteAppointment() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('appointments').delete().eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['appointments'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

export function useSetAppointmentStatus() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ id, status }: { id: string; status: AppointmentStatus }) => {
      const { error } = await supabase.from('appointments').update({ status }).eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['appointments'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

// ---------------- Sales (POS) ----------------
export function useSalesByRange(start: string, end: string) {
  return useQuery({
    queryKey: ['sales', start, end],
    queryFn: async () => {
      const userId = await uid();
      const { data, error } = await supabase
        .from('sales')
        .select('*, sale_items(*, barber:barbers(id,name)), customer:customers(id,name)')
        .eq('user_id', userId)
        .gte('created_at', start)
        .lte('created_at', end)
        .order('created_at', { ascending: false });
      if (error) throw error;
      return data as Sale[];
    },
    ...stale(30000),
  });
}

export interface CartItem {
  item_type: 'service' | 'product' | 'package';
  ref_id: string | null;
  name: string;
  unit_price: number;
  quantity: number;
  barber_id?: string | null;
}

export function useCreateSale() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (payload: {
      customer_id: string | null;
      items: CartItem[];
      discount: number;
      payment_method: PaymentMethod;
      installments: number;
    }) => {
      // Toda a venda (sale + sale_items + transação + baixa de estoque)
      // acontece em uma única transação no banco (função create_sale,
      // migration 0005) — antes eram 5+ chamadas separadas, sem garantia
      // de atomicidade e com risco de corrida na baixa de estoque quando
      // dois caixas vendem o mesmo produto ao mesmo tempo.
      const { data: saleId, error } = await supabase.rpc('create_sale', {
        p_customer_id: payload.customer_id,
        p_items: payload.items,
        p_discount: payload.discount,
        p_payment_method: payload.payment_method,
        p_installments: payload.installments,
      });
      if (error) throw error;

      const subtotal = payload.items.reduce((s, i) => s + i.unit_price * i.quantity, 0);
      const total = Math.max(0, subtotal - payload.discount);
      return { saleId: saleId as string, total };
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['sales'] });
      qc.invalidateQueries({ queryKey: ['transactions'] });
      qc.invalidateQueries({ queryKey: ['products'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
      qc.invalidateQueries({ queryKey: ['customers'] });
    },
  });
}

// ---------------- Transactions (finance) ----------------
export function useTransactionsByRange(start: string, end: string) {
  return useQuery({
    queryKey: ['transactions', start, end],
    queryFn: async () => {
      const userId = await uid();
      const { data, error } = await supabase
        .from('transactions')
        .select('*')
        .eq('user_id', userId)
        .gte('created_at', start)
        .lte('created_at', end)
        .order('created_at', { ascending: false });
      if (error) throw error;
      return data as Transaction[];
    },
    ...stale(30000),
  });
}

export function useCashExpenseTotal(start: string, end: string) {
  return useQuery({
    queryKey: ['cash-expense-total', start, end],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('cash_expense_total', {
        p_start: start,
        p_end: end,
      });
      if (error) throw error;
      return Number(data ?? 0);
    },
    ...stale(30000),
  });
}

export function useUpsertTransaction() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (payload: Partial<Transaction> & { type: 'revenue' | 'expense'; category: string; description: string; amount: number }) => {
      if (!payload.description.trim()) throw new Error('Descricao obrigatoria');
      if (!Number.isFinite(payload.amount) || payload.amount <= 0) throw new Error('Valor deve ser maior que zero');
      const userId = await uid();
      const { id, ...rest } = payload as Record<string, unknown>;
      const body = { ...rest, user_id: userId };
      if (id) {
        const { data, error } = await supabase.from('transactions').update(body).eq('id', id).select().maybeSingle();
        if (error) throw error;
        return data;
      }
      const { data, error } = await supabase.from('transactions').insert(body).select().maybeSingle();
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['transactions'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

export function useDeleteTransaction() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('transactions').delete().eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['transactions'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

// ---------------- Cash sessions ----------------
export function useOpenCashSession() {
  return useQuery({
    queryKey: ['cash-open'],
    queryFn: async () => {
      const userId = await uid();
      const { data, error } = await supabase
        .from('cash_sessions')
        .select('*')
        .eq('user_id', userId)
        .eq('status', 'open')
        .order('opened_at', { ascending: false })
        .maybeSingle();
      if (error) throw error;
      return data as CashSession | null;
    },
    ...stale(15000),
  });
}

export function useOpenCash() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (opening: number) => {
      if (!Number.isFinite(opening) || opening < 0) throw new Error('Valor de abertura invalido');
      const userId = await uid();
      const { data, error } = await supabase
        .from('cash_sessions')
        .insert({ user_id: userId, opening_amount: opening, status: 'open' })
        .select()
        .maybeSingle();
      if (error) throw error;
      return data;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['cash-open'] }),
  });
}

export function useCloseCash() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ id, closing }: { id: string; closing: number }) => {
      const { data, error } = await supabase.rpc('close_cash_session', {
        p_session_id: id,
        p_closing_amount: closing,
      });
      if (error) throw error;
      const expected = Number(data);
      if (!Number.isFinite(expected)) throw new Error('O servidor retornou um total de caixa inválido.');
      return expected;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['cash-open'] }),
  });
}

// ---------------- Profile ----------------
export function useProfile() {
  return useQuery({
    queryKey: ['profile'],
    queryFn: async () => {
      const { data: { user } } = await supabase.auth.getUser();
      if (!user) return null;
      const { data, error } = await supabase.from('profiles').select('*').eq('id', user.id).maybeSingle();
      if (error) throw error;
      return data;
    },
    ...stale(60000),
  });
}

// ---------------- Audit Logs ----------------
export function useAuditLogs(limit = 50) {
  return useQuery({
    queryKey: ['audit-logs', limit],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase
        .from('audit_logs')
        .select('*')
        .eq('user_id', id)
        .order('created_at', { ascending: false })
        .limit(limit);
      if (error) throw error;
      return data as AuditLog[];
    },
    ...stale(30000),
  });
}

// ---------------- Equipe (multiusuário) ----------------
// Diferente das demais entidades, a equipe é sempre lida/gravada pelo
// owner_id do PRÓPRIO usuário logado (não pelo tenant resolvido) — só o
// dono da conta convida gente, então aqui usamos o id bruto de propósito.
export function useTeamMembers() {
  return useQuery({
    queryKey: ['team-members'],
    queryFn: async () => {
      const { data: { user } } = await supabase.auth.getUser();
      if (!user) return [];
      const { data, error } = await supabase
        .from('team_members')
        .select('*')
        .eq('owner_id', user.id)
        .order('invited_at', { ascending: false });
      if (error) throw error;
      return data as TeamMember[];
    },
    ...stale(30000),
  });
}

export function useInviteTeamMember() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (input: { email: string; role: Exclude<UserRole, 'owner'> }) => {
      const { data: { user } } = await supabase.auth.getUser();
      if (!user) throw new Error('Sem usuário');
      const { error } = await supabase
        .from('team_members')
        .insert({ owner_id: user.id, email: input.email.trim().toLowerCase(), role: input.role });
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['team-members'] }),
  });
}

export function useRevokeTeamMember() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('team_members').update({ status: 'revoked' }).eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['team-members'] }),
  });
}

export function useDeleteTeamMember() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('team_members').delete().eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['team-members'] }),
  });
}

// ---------------- Identidade da empresa (nome + logo) ----------------
export interface CompanySettings {
  id: string;
  user_id: string;
  name: string;
  phone: string | null;
  email: string | null;
  address: string | null;
  logo_url: string | null;
}

export function useCompanySettings() {
  return useQuery({
    queryKey: ['company-settings'],
    queryFn: async () => {
      const id = await uid();
      const { data, error } = await supabase
        .from('company_settings')
        .select('*')
        .eq('user_id', id)
        .maybeSingle();
      if (error) throw error;
      return data as CompanySettings | null;
    },
    ...stale(60000),
  });
}

// Usado na tela de login: ainda não há usuário autenticado, então não dá
// para resolver "de qual tenant" pegar a marca. Como cada cliente roda seu
// próprio projeto Supabase (uma barbearia por deployment — ver nota na
// migration 0007), só existe uma linha nessa tabela na prática.
export function usePublicCompanySettings() {
  return useQuery({
    queryKey: ['company-settings-public'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('public_company_branding')
        .select('name, logo_url')
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as Pick<CompanySettings, 'name' | 'logo_url'> | null;
    },
    ...stale(60000),
  });
}

export function useUpdateCompanySettings() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (input: { name: string; phone: string; email: string; address: string }) => {
      const id = await uid();
      const { error } = await supabase
        .from('company_settings')
        .upsert({ user_id: id, ...input }, { onConflict: 'user_id' });
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['company-settings'] }),
  });
}

export function useUploadLogo() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (file: File) => {
      const id = await uid();
      const ext = file.name.split('.').pop() ?? 'png';
      const path = `${id}/logo.${ext}`;

      const { error: uploadErr } = await supabase.storage
        .from('company-logos')
        .upload(path, file, { upsert: true });
      if (uploadErr) throw uploadErr;

      const { data: pub } = supabase.storage.from('company-logos').getPublicUrl(path);
      // cache-bust: sem isso, o navegador mostra a logo antiga em cache
      // depois de trocar (mesmo nome de arquivo, mesma URL).
      const logoUrl = `${pub.publicUrl}?v=${Date.now()}`;

      const { error: upsertErr } = await supabase
        .from('company_settings')
        .upsert({ user_id: id, logo_url: logoUrl }, { onConflict: 'user_id' });
      if (upsertErr) throw upsertErr;

      return logoUrl;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['company-settings'] }),
  });
}
