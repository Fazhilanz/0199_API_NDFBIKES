-- =====================================================================
-- Migrasi 2: fungsi (cek admin, buat transaksi, void transaksi)
-- Transaksi dan void dijalankan DI DATABASE dalam satu proses.
-- Jika salah satu langkah gagal, semuanya dibatalkan (REQ-TRX-8, REQ-TRX-11).
-- =====================================================================

-- ---------- Cek apakah pengguna yang sedang login adalah admin ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.users u where u.id = auth.uid() and u.role = 'admin'
  );
$$;

-- ---------- Buat transaksi ----------
-- p_items contoh: [{"product_id": "uuid-1", "jumlah": 2}, {"product_id": "uuid-2", "jumlah": 1}]
-- Mengembalikan id transaksi yang baru dibuat.
create or replace function public.create_transaction(
  p_metode public.payment_method,
  p_items  jsonb
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid        uuid := auth.uid();
  v_nama_kasir varchar(100);
  v_trx_id     uuid;
  v_nomor      varchar(50);
  v_total      bigint := 0;
  v_prod       public.products%rowtype;
  r            record;
begin
  if v_uid is null then
    raise exception 'Belum login';
  end if;

  select nama into v_nama_kasir from public.users where id = v_uid;
  if v_nama_kasir is null then
    raise exception 'Akun tidak ditemukan';
  end if;

  -- REQ-TRX-5: keranjang kosong ditolak
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Keranjang kosong';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_items) x
    where (x ->> 'product_id') is null or coalesce((x ->> 'jumlah')::int, 0) <= 0
  ) then
    raise exception 'Data item tidak valid';
  end if;

  -- Tahap 1: kunci baris produk, cek stok (REQ-TRX-4), hitung total
  for r in
    select (x ->> 'product_id')::uuid as pid, sum((x ->> 'jumlah')::int)::int as qty
    from jsonb_array_elements(p_items) x
    group by 1
    order by 1
  loop
    select * into v_prod from public.products where id = r.pid for update;
    if not found then
      raise exception 'Produk tidak ditemukan';
    end if;
    if v_prod.stok < r.qty then
      raise exception 'Stok tidak cukup untuk produk %', v_prod.nama;
    end if;
    v_total := v_total + v_prod.harga_jual * r.qty;
  end loop;

  -- Tahap 2: simpan transaksi
  v_nomor := 'TRX-' || to_char(now() at time zone 'Asia/Jakarta', 'YYYYMMDD')
             || '-' || lpad(nextval('public.trx_number_seq')::text, 5, '0');

  insert into public.transactions (nomor_transaksi, user_id, nama_kasir, metode_bayar, total)
  values (v_nomor, v_uid, v_nama_kasir, p_metode, v_total)
  returning id into v_trx_id;

  -- Tahap 3: simpan item (salinan nama dan harga) dan kurangi stok
  for r in
    select (x ->> 'product_id')::uuid as pid, sum((x ->> 'jumlah')::int)::int as qty
    from jsonb_array_elements(p_items) x
    group by 1
    order by 1
  loop
    select * into v_prod from public.products where id = r.pid;

    insert into public.transaction_items
      (transaction_id, product_id, nama_produk, harga_beli, harga_jual, jumlah)
    values
      (v_trx_id, v_prod.id, v_prod.nama, v_prod.harga_beli, v_prod.harga_jual, r.qty);

    update public.products set stok = stok - r.qty where id = r.pid;
  end loop;

  -- Tahap 4: catat pemasukan ke cashflow otomatis
  insert into public.cashflow (jenis, nominal, tanggal, keterangan, transaction_id)
  values ('masuk', v_total, (now() at time zone 'Asia/Jakarta')::date, 'Penjualan ' || v_nomor, v_trx_id);

  return v_trx_id;
end $$;

-- ---------- Void transaksi (hanya admin) ----------
create or replace function public.void_transaction(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_trx public.transactions%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Hanya admin yang boleh melakukan void';
  end if;

  select * into v_trx from public.transactions where id = p_id for update;
  if not found then
    raise exception 'Transaksi tidak ditemukan';
  end if;
  if v_trx.status = 'void' then
    raise exception 'Transaksi sudah void';
  end if;

  update public.transactions set status = 'void' where id = p_id;

  -- Kembalikan stok (produk yang sudah dihapus dilewati karena product_id-nya NULL)
  update public.products p
     set stok = p.stok + i.jumlah
    from public.transaction_items i
   where i.transaction_id = p_id and i.product_id = p.id;

  -- Catat pengeluaran otomatis senilai total transaksi
  insert into public.cashflow (jenis, nominal, tanggal, keterangan, transaction_id)
  values ('keluar', v_trx.total, (now() at time zone 'Asia/Jakarta')::date,
          'Void ' || v_trx.nomor_transaksi, p_id);
end $$;

-- ---------- Hak eksekusi: hanya pengguna yang sudah login ----------
revoke all on function public.is_admin()                                       from public, anon;
revoke all on function public.create_transaction(public.payment_method, jsonb) from public, anon;
revoke all on function public.void_transaction(uuid)                           from public, anon;

grant execute on function public.is_admin()                                       to authenticated;
grant execute on function public.create_transaction(public.payment_method, jsonb) to authenticated;
grant execute on function public.void_transaction(uuid)                           to authenticated;
