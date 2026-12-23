-- =====================================================================
-- NDFBIKES Backend (Supabase PostgreSQL)
-- Migrasi 1: tipe data, tabel, index, trigger
-- Acuan: SRS NDFBIKES v0.3 (Bab 3 dan Bab 6)
-- =====================================================================

-- ---------- Tipe ENUM ----------
create type public.user_role      as enum ('admin', 'kasir');
create type public.payment_method as enum ('tunai', 'transfer');
create type public.trx_status     as enum ('aktif', 'void');
create type public.cash_type      as enum ('masuk', 'keluar');

-- ---------- users (profil pengguna) ----------
-- Password TIDAK disimpan di tabel ini. Password dikelola Supabase Auth (auth.users).
create table public.users (
  id         uuid primary key references auth.users (id) on delete cascade,
  nama       varchar(100) not null check (length(btrim(nama)) > 0),
  username   varchar(50)  not null unique check (username ~ '^[a-z0-9._-]+$'),
  role       public.user_role not null default 'kasir',
  created_at timestamptz  not null default now()
);

-- ---------- categories ----------
create table public.categories (
  id         uuid primary key default gen_random_uuid(),
  nama       varchar(100) not null unique check (length(btrim(nama)) > 0),
  created_at timestamptz  not null default now()
);

-- ---------- products ----------
-- category_id memakai ON DELETE RESTRICT: kategori yang masih dipakai produk tidak bisa dihapus (REQ-KAT-4)
create table public.products (
  id           uuid primary key default gen_random_uuid(),
  nama         varchar(150) not null check (length(btrim(nama)) > 0),
  category_id  uuid         not null references public.categories (id) on delete restrict,
  harga_beli   bigint       not null check (harga_beli > 0),
  harga_jual   bigint       not null check (harga_jual > 0),
  stok         integer      not null default 0 check (stok >= 0),
  stok_minimum integer      not null default 0 check (stok_minimum >= 0),
  sku          varchar(50)  not null unique check (length(btrim(sku)) > 0),
  foto_url     text,
  created_at   timestamptz  not null default now(),
  updated_at   timestamptz  not null default now()
);
create index idx_products_category on public.products (category_id);

-- ---------- transactions ----------
-- user_id boleh NULL (akun kasir bisa dihapus), nama_kasir menyimpan salinan nama (REQ-TRX-9)
create sequence public.trx_number_seq;

create table public.transactions (
  id              uuid primary key default gen_random_uuid(),
  nomor_transaksi varchar(50) not null unique,
  user_id         uuid references public.users (id) on delete set null,
  nama_kasir      varchar(100) not null,
  metode_bayar    public.payment_method not null,
  total           bigint not null check (total > 0),
  status          public.trx_status not null default 'aktif',
  created_at      timestamptz not null default now()
);
create index idx_transactions_created_at on public.transactions (created_at desc);

-- ---------- transaction_items ----------
-- Menyimpan salinan nama dan harga saat transaksi terjadi (REQ-PROD-6, REQ-TRX-9)
create table public.transaction_items (
  id             uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.transactions (id) on delete cascade,
  product_id     uuid references public.products (id) on delete set null,
  nama_produk    varchar(150) not null,
  harga_beli     bigint  not null check (harga_beli > 0),
  harga_jual     bigint  not null check (harga_jual > 0),
  jumlah         integer not null check (jumlah > 0)
);
create index idx_items_transaction on public.transaction_items (transaction_id);

-- ---------- cashflow ----------
-- transaction_id NULL  = catatan manual admin
-- transaction_id terisi = catatan otomatis (penjualan = masuk, void = keluar)
create table public.cashflow (
  id             uuid primary key default gen_random_uuid(),
  jenis          public.cash_type not null,
  nominal        bigint not null check (nominal > 0),
  tanggal        date   not null default ((now() at time zone 'Asia/Jakarta')::date),
  keterangan     text   not null default '',
  transaction_id uuid references public.transactions (id) on delete restrict,
  created_at     timestamptz not null default now()
);
-- Satu transaksi maksimal punya 1 catatan masuk dan 1 catatan keluar (void)
create unique index uq_cashflow_trx_jenis
  on public.cashflow (transaction_id, jenis) where transaction_id is not null;
create index idx_cashflow_tanggal on public.cashflow (tanggal);

-- ---------- Trigger: updated_at produk ----------
create function public.set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create trigger trg_products_updated_at
  before update on public.products
  for each row execute function public.set_updated_at();

-- ---------- Trigger: buat profil saat akun Auth dibuat ----------
-- Peran SELALU 'kasir' (REQ-AUTH-4). Peran tidak pernah diambil dari data kiriman aplikasi.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.users (id, nama, username, role)
  values (
    new.id,
    coalesce(nullif(btrim(new.raw_user_meta_data ->> 'nama'), ''), 'Tanpa Nama'),
    coalesce(nullif(btrim(new.raw_user_meta_data ->> 'username'), ''), split_part(new.email, '@', 1)),
    'kasir'
  );
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();
