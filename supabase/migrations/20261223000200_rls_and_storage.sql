-- =====================================================================
-- Migrasi 3: Row Level Security (hak akses per peran) dan bucket foto
-- Aturan ini adalah penjaga sebenarnya (REQ-AUTH-8). Menyembunyikan menu
-- di aplikasi saja tidak cukup.
-- =====================================================================

alter table public.users             enable row level security;
alter table public.categories        enable row level security;
alter table public.products          enable row level security;
alter table public.transactions      enable row level security;
alter table public.transaction_items enable row level security;
alter table public.cashflow          enable row level security;

-- ---------- users ----------
-- Semua pengguna melihat profilnya sendiri, admin melihat semua.
-- Tambah dan hapus akun dilakukan lewat Edge Function (service role), bukan langsung dari aplikasi.
create policy users_select on public.users
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

create policy users_update_admin on public.users
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ---------- categories ----------
create policy categories_select on public.categories
  for select to authenticated using (true);
create policy categories_insert on public.categories
  for insert to authenticated with check (public.is_admin());
create policy categories_update on public.categories
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy categories_delete on public.categories
  for delete to authenticated using (public.is_admin());

-- ---------- products ----------
-- Kasir hanya boleh melihat (REQ-PROD-10). Pengurangan stok saat transaksi
-- dilakukan oleh fungsi create_transaction, bukan update langsung.
create policy products_select on public.products
  for select to authenticated using (true);
create policy products_insert on public.products
  for insert to authenticated with check (public.is_admin());
create policy products_update on public.products
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy products_delete on public.products
  for delete to authenticated using (public.is_admin());

-- ---------- transactions dan transaction_items ----------
-- Hanya bisa dibaca. Pembuatan lewat create_transaction, pembatalan lewat void_transaction.
create policy transactions_select on public.transactions
  for select to authenticated using (true);
create policy transaction_items_select on public.transaction_items
  for select to authenticated using (true);

-- ---------- cashflow ----------
-- Hanya admin (REQ-CASH-8). Catatan otomatis (transaction_id terisi) tidak bisa diubah/dihapus (REQ-CASH-6).
create policy cashflow_select on public.cashflow
  for select to authenticated using (public.is_admin());
create policy cashflow_insert on public.cashflow
  for insert to authenticated with check (public.is_admin() and transaction_id is null);
create policy cashflow_update on public.cashflow
  for update to authenticated
  using (public.is_admin() and transaction_id is null)
  with check (public.is_admin() and transaction_id is null);
create policy cashflow_delete on public.cashflow
  for delete to authenticated
  using (public.is_admin() and transaction_id is null);

-- ---------- Storage: bucket foto produk ----------
-- Maksimal 2 MB per file (SRS 5.1). Foto bisa dibaca publik, hanya admin yang boleh mengunggah.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-photos', 'product-photos', true, 2097152,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy "foto produk dapat dibaca" on storage.objects
  for select using (bucket_id = 'product-photos');
create policy "admin unggah foto produk" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'product-photos' and public.is_admin());
create policy "admin ubah foto produk" on storage.objects
  for update to authenticated
  using (bucket_id = 'product-photos' and public.is_admin());
create policy "admin hapus foto produk" on storage.objects
  for delete to authenticated
  using (bucket_id = 'product-photos' and public.is_admin());
