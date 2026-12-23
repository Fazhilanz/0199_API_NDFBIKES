-- =====================================================================
-- Migrasi 6: penyelarasan skema dengan Kamus Data SRS NDFBIKES v0.2
-- (Appendix B, halaman 33) agar kolom dan relasi tepat sesuai dokumen.
-- =====================================================================

-- ---------- users: tambah password_hash ----------
-- Nilai hash diambil dari Supabase Auth (auth.users.encrypted_password),
-- sehingga password tetap dikelola Supabase Auth (SRS 5.3) sementara
-- kolom yang diminta Kamus Data tetap tersedia.
alter table public.users add column if not exists password_hash varchar(255);

update public.users u
   set password_hash = coalesce(a.encrypted_password, '')
  from auth.users a
 where a.id = u.id
   and (u.password_hash is null or u.password_hash = '');

alter table public.users alter column password_hash set not null;

-- Kamus Data tidak mendefinisikan default untuk role; peran diberikan
-- oleh trigger (kasir) atau oleh admin lewat Edge Function.
alter table public.users alter column role drop default;

-- Kamus Data tidak membatasi format karakter username.
alter table public.users drop constraint if exists users_username_check;

-- ---------- Trigger profil: sertakan password_hash ----------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_nama     varchar(100);
  v_username varchar(50);
begin
  v_nama := coalesce(
    nullif(btrim(new.raw_user_meta_data ->> 'nama'), ''),
    'Tanpa Nama'
  );
  v_username := lower(btrim(coalesce(
    nullif(new.raw_user_meta_data ->> 'username', ''),
    split_part(new.email, '@', 1)
  )));

  begin
    insert into public.users (id, nama, username, password_hash, role)
    values (new.id, v_nama, v_username, coalesce(new.encrypted_password, ''), 'kasir');
  exception
    when unique_violation then
      raise exception 'Username sudah dipakai' using errcode = '23505';
  end;

  return new;
end $$;

-- Jaga password_hash tetap sinkron saat password diubah/direset.
create or replace function public.sync_user_password_hash() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.encrypted_password is not null then
    update public.users
       set password_hash = new.encrypted_password
     where id = new.id;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_password_updated on auth.users;
create trigger on_auth_user_password_updated
  after update of encrypted_password on auth.users
  for each row execute function public.sync_user_password_hash();

-- ---------- transactions: hapus nama_kasir, user_id NOT NULL ----------
alter table public.transactions drop column if exists nama_kasir;

alter table public.transactions alter column user_id set not null;

alter table public.transactions drop constraint if exists transactions_user_id_fkey;
alter table public.transactions
  add constraint transactions_user_id_fkey
  foreign key (user_id) references public.users (id) on delete restrict;

-- Fungsi transaksi disesuaikan: nama kasir dibaca lewat relasi user_id.
create or replace function public.create_transaction(
  p_metode public.payment_method,
  p_items  jsonb
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid    uuid := auth.uid();
  v_trx_id uuid;
  v_nomor  varchar(50);
  v_total  bigint := 0;
  v_prod   public.products%rowtype;
  r        record;
begin
  if v_uid is null then
    raise exception 'Belum login';
  end if;

  if not exists (select 1 from public.users where id = v_uid) then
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
    if coalesce(v_prod.stok, 0) < r.qty then
      raise exception 'Stok tidak cukup untuk produk %', v_prod.nama;
    end if;
    v_total := v_total + v_prod.harga_jual * r.qty;
  end loop;

  -- Tahap 2: simpan transaksi (tanpa kolom nama_kasir; nama diambil dari users)
  v_nomor := 'TRX-' || to_char(now() at time zone 'Asia/Jakarta', 'YYYYMMDD')
             || '-' || lpad(nextval('public.trx_number_seq')::text, 5, '0');

  insert into public.transactions (nomor_transaksi, user_id, metode_bayar, total)
  values (v_nomor, v_uid, p_metode, v_total)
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

    update public.products set stok = coalesce(stok, 0) - r.qty where id = r.pid;
  end loop;

  -- Tahap 4: catat pemasukan ke cashflow otomatis
  insert into public.cashflow (jenis, nominal, tanggal, keterangan, transaction_id)
  values ('masuk', v_total, (now() at time zone 'Asia/Jakarta')::date, 'Penjualan ' || v_nomor, v_trx_id);

  return v_trx_id;
end $$;

revoke all on function public.create_transaction(public.payment_method, jsonb) from public, anon;
grant execute on function public.create_transaction(public.payment_method, jsonb) to authenticated;

-- ---------- transaction_items: hapus CHECK tambahan ----------
alter table public.transaction_items drop constraint if exists transaction_items_harga_beli_check;
alter table public.transaction_items drop constraint if exists transaction_items_harga_jual_check;

-- ---------- cashflow: keterangan nullable, tanggal tanpa default, hapus index tambahan ----------
alter table public.cashflow alter column keterangan drop not null;
alter table public.cashflow alter column keterangan drop default;
alter table public.cashflow alter column tanggal drop default;
drop index if exists public.uq_cashflow_trx_jenis;
