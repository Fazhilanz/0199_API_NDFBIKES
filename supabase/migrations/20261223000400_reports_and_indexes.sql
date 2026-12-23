-- =====================================================================
-- Migrasi 5: RPC ringkasan cashflow dan laporan + index pendukung
-- Acuan: SRS NDFBIKES v0.2 (REQ-CASH-5, REQ-REP-1 s/d REQ-REP-6)
-- Semua fungsi memeriksa peran admin di database, bukan hanya di UI.
-- =====================================================================

-- ---------- Index untuk pencarian dan laporan ----------
create index if not exists idx_items_product
  on public.transaction_items (product_id);
create index if not exists idx_transactions_status_created
  on public.transactions (status, created_at desc);

create extension if not exists pg_trgm with schema extensions;
create index if not exists idx_products_nama_trgm
  on public.products using gin (nama extensions.gin_trgm_ops);
create index if not exists idx_categories_nama_trgm
  on public.categories using gin (nama extensions.gin_trgm_ops);

-- ---------- Ringkasan cashflow per rentang tanggal ----------
-- Jika p_start/p_end NULL, memakai bulan berjalan (zona Asia/Jakarta)
-- sesuai REQ-CASH-5. Hanya admin yang boleh memanggil (REQ-CASH-8).
create or replace function public.cashflow_summary(
  p_start date default null,
  p_end   date default null
) returns table (
  tanggal_awal  date,
  tanggal_akhir date,
  total_masuk   bigint,
  total_keluar  bigint,
  saldo         bigint
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_today  date := (now() at time zone 'Asia/Jakarta')::date;
  v_start  date;
  v_end    date;
  v_masuk  bigint;
  v_keluar bigint;
begin
  if not public.is_admin() then
    raise exception 'Hanya admin yang boleh mengakses cashflow' using errcode = '42501';
  end if;

  v_start := coalesce(p_start, date_trunc('month', v_today)::date);
  v_end   := coalesce(p_end, (date_trunc('month', v_today) + interval '1 month - 1 day')::date);

  if v_end < v_start then
    raise exception 'Rentang tanggal tidak valid';
  end if;

  select
    coalesce(sum(c.nominal) filter (where c.jenis = 'masuk'), 0)::bigint,
    coalesce(sum(c.nominal) filter (where c.jenis = 'keluar'), 0)::bigint
  into v_masuk, v_keluar
  from public.cashflow c
  where c.tanggal between v_start and v_end;

  return query select v_start, v_end, v_masuk, v_keluar, (v_masuk - v_keluar);
end $$;

-- ---------- Ringkasan penjualan dan laba kotor ----------
-- Hanya transaksi aktif. p_end NULL berarti laporan harian (satu tanggal).
create or replace function public.report_summary(
  p_start date default null,
  p_end   date default null
) returns table (
  total_penjualan bigint,
  jumlah_transaksi bigint,
  total_harga_beli bigint,
  laba_kotor bigint
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_start date;
  v_end   date;
  v_from  timestamptz;
  v_to    timestamptz;
  v_total bigint;
  v_jml   bigint;
  v_beli  bigint;
begin
  if not public.is_admin() then
    raise exception 'Hanya admin yang boleh mengakses laporan' using errcode = '42501';
  end if;

  v_start := coalesce(p_start, v_today);
  v_end   := coalesce(p_end, v_start);

  if v_end < v_start then
    raise exception 'Rentang tanggal tidak valid';
  end if;

  v_from := v_start::timestamp at time zone 'Asia/Jakarta';
  v_to   := (v_end + 1)::timestamp at time zone 'Asia/Jakarta';

  select
    coalesce(sum(t.total), 0)::bigint,
    count(*)::bigint
  into v_total, v_jml
  from public.transactions t
  where t.status = 'aktif'
    and t.created_at >= v_from
    and t.created_at < v_to;

  select coalesce(sum(i.harga_beli * i.jumlah), 0)::bigint
  into v_beli
  from public.transaction_items i
  join public.transactions t on t.id = i.transaction_id
  where t.status = 'aktif'
    and t.created_at >= v_from
    and t.created_at < v_to;

  return query select v_total, v_jml, v_beli, (v_total - v_beli);
end $$;

-- ---------- Lima produk terlaris (REQ-REP-4) ----------
create or replace function public.report_top_products(
  p_start date default null,
  p_end   date default null,
  p_limit integer default 5
) returns table (
  peringkat       integer,
  product_id      uuid,
  nama_produk     varchar(150),
  total_terjual   bigint,
  total_penjualan bigint
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_start date;
  v_end   date;
  v_from  timestamptz;
  v_to    timestamptz;
  v_limit integer;
begin
  if not public.is_admin() then
    raise exception 'Hanya admin yang boleh mengakses laporan' using errcode = '42501';
  end if;

  v_start := coalesce(p_start, v_today);
  v_end   := coalesce(p_end, v_start);

  if v_end < v_start then
    raise exception 'Rentang tanggal tidak valid';
  end if;

  v_from  := v_start::timestamp at time zone 'Asia/Jakarta';
  v_to    := (v_end + 1)::timestamp at time zone 'Asia/Jakarta';
  v_limit := greatest(1, least(coalesce(p_limit, 5), 50));

  return query
  select
    row_number() over (
      order by sum(i.jumlah) desc, i.nama_produk asc
    )::integer as peringkat,
    i.product_id,
    i.nama_produk,
    sum(i.jumlah)::bigint as total_terjual,
    sum(i.harga_jual * i.jumlah)::bigint as total_penjualan
  from public.transaction_items i
  join public.transactions t on t.id = i.transaction_id
  where t.status = 'aktif'
    and t.created_at >= v_from
    and t.created_at < v_to
  group by i.product_id, i.nama_produk
  order by sum(i.jumlah) desc, i.nama_produk asc
  limit v_limit;
end $$;

-- ---------- Grafik batang penjualan harian dalam satu bulan ----------
-- Mengembalikan seluruh tanggal dalam bulan terpilih, termasuk hari
-- tanpa penjualan (total 0), untuk REQ-REP-5.
create or replace function public.report_sales_chart(
  p_month date default null
) returns table (
  tanggal         date,
  total_penjualan bigint
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_start date;
  v_end   date;
  v_from  timestamptz;
  v_to    timestamptz;
begin
  if not public.is_admin() then
    raise exception 'Hanya admin yang boleh mengakses laporan' using errcode = '42501';
  end if;

  v_start := date_trunc('month', coalesce(p_month, v_today))::date;
  v_end   := (v_start + interval '1 month - 1 day')::date;
  v_from  := v_start::timestamp at time zone 'Asia/Jakarta';
  v_to    := (v_end + 1)::timestamp at time zone 'Asia/Jakarta';

  return query
  select
    gs.tanggal::date as tanggal,
    coalesce(sum(t.total), 0)::bigint as total_penjualan
  from generate_series(v_start, v_end, interval '1 day') as gs(tanggal)
  left join public.transactions t
    on t.status = 'aktif'
   and t.created_at >= v_from
   and t.created_at < v_to
   and (t.created_at at time zone 'Asia/Jakarta')::date = gs.tanggal::date
  group by gs.tanggal
  order by gs.tanggal;
end $$;

-- ---------- Hak eksekusi: hanya pengguna yang sudah login ----------
revoke all on function public.cashflow_summary(date, date) from public, anon;
revoke all on function public.report_summary(date, date) from public, anon;
revoke all on function public.report_top_products(date, date, integer) from public, anon;
revoke all on function public.report_sales_chart(date) from public, anon;

grant execute on function public.cashflow_summary(date, date) to authenticated;
grant execute on function public.report_summary(date, date) to authenticated;
grant execute on function public.report_top_products(date, date, integer) to authenticated;
grant execute on function public.report_sales_chart(date) to authenticated;
