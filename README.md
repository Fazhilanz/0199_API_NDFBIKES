// NDFBIKES Backend

Backend aplikasi NDFBIKES (POS toko sepeda) memakai **Supabase** (PostgreSQL, Auth, Storage, Edge Functions).
Repo ini berisi skema database, fungsi transaksi/laporan, aturan hak akses, Edge Function manajemen pengguna, dan data awal. Acuan: **SRS NDFBIKES v0.2**.

## Isi Berkas

| Berkas | Fungsi |
|---|---|
| `supabase/migrations/20261223000000_init_schema.sql` | Tabel, constraint, index, trigger |
| `supabase/migrations/20261223000100_functions.sql` | `create_transaction`, `void_transaction`, `is_admin` |
| `supabase/migrations/20261223000200_rls_and_storage.sql` | Hak akses per peran (RLS) dan bucket foto produk |
| `supabase/migrations/20261223000300_auth_hardening.sql` | Normalisasi username, cek username tersedia, larangan admin ubah akun sendiri |
| `supabase/migrations/20261223000400_reports_and_indexes.sql` | RPC ringkasan cashflow, laporan, dan index pencarian/laporan |
| `supabase/migrations/20261223000500_align_kamus_data.sql` | Penyelarasan kolom/relasi dengan Kamus Data SRS (`password_hash`, `user_id NOT NULL`, `cashflow`, dll.) |
| `supabase/functions/admin-users/index.ts` | Edge Function CRUD akun pengguna oleh admin |
| `supabase/seed.sql` | Data awal dan promosi akun admin |

## Skema Database

Skema mengikuti Kamus Data SRS NDFBIKES v0.2 (6 tabel: `users`, `categories`, `products`, `transactions`, `transaction_items`, `cashflow`):
- `users.password_hash` disimpan sebagai hash dari Supabase Auth (`auth.users.encrypted_password`) dan otomatis disinkronkan saat password diubah/direset.
- `transactions.user_id` bertipe `NOT NULL` dengan `ON DELETE RESTRICT`; kolom `nama_kasir` tidak ada (nama kasir dibaca lewat relasi `users`).
- `cashflow.keterangan` nullable dan `cashflow.tanggal` tidak memiliki default di database (tanggal diisi aplikasi/fungsi transaksi).

## Prasyarat

Node.js 20 atau lebih baru, Git, VS Code, Docker (untuk Supabase lokal), dan akun Supabase.

## Menjalankan Lokal

```bash
npx supabase start
npx supabase db reset
npx supabase functions serve admin-users
```

## Autentikasi (Username dan Email Internal)

SRS meminta register/login memakai **username**, sedangkan Supabase Auth memakai email. Konvensi backend:
- Email internal akun = `<username>@<USER_EMAIL_DOMAIN>`, default domain `ndfbikes.app`. Contoh username `admin` -> `admin@ndfbikes.app`.
- Saat register lewat Supabase Auth (`signUpWith(Email)`), kirim metadata `{ "nama": "...", "username": "..." }`. Trigger `handle_new_user` otomatis membuat profil di `public.users` dengan peran **kasir**.
- Username dinormalisasi huruf kecil tanpa spasi di tepi; validasi format untuk email internal (`a-z`, `0-9`, `.`, `_`, `-`, maksimal 50 karakter) dilakukan lewat RPC/Edge Function.
- Password minimal **8 karakter** (sesuai REQ-AUTH-3). Pada project Supabase hosted, atur juga Authentication > Providers > Email > Minimum password length = 8.
- Sebelum register, aplikasi bisa memanggil RPC `is_username_available(p_username)` untuk menampilkan pesan error yang jelas.
- Logout dilakukan di sisi aplikasi dengan menghapus sesi JWT dan Refresh Token.

Contoh memanggil RPC:

```kotlin
// Supabase Kotlin SDK
val tersedia = supabase.postgrest.rpc(
    "is_username_available",
    mapOf("p_username" to username)
)
```

## Edge Function Manajemen Pengguna

Function `admin-users` membutuhkan header `Authorization: Bearer <access_token admin>`.
Tambahkan environment variable `USER_EMAIL_DOMAIN` bila domain email internal berbeda dari `ndfbikes.app`.

Deploy:

```bash
npx supabase functions deploy admin-users
```

Aksi (body JSON, method POST):

| Aksi | Body | Acuan SRS |
|---|---|---|
| Tambah akun | `{"action":"create","nama":"Budi","username":"budi","password":"rahasia123","role":"kasir"}` | REQ-USER-2 |
| Ubah akun | `{"action":"update","id":"<uuid>","nama":"Budi","username":"budi","role":"admin"}` | REQ-USER-3 |
| Reset password kasir | `{"action":"reset_password","id":"<uuid>","password":"baru12345"}` | REQ-USER-4 |
| Hapus akun kasir | `{"action":"delete","id":"<uuid>"}` | REQ-USER-5 |

Aturan yang dijaga di server:
- Hanya admin yang boleh memanggil.
- Admin tidak bisa mengubah atau menghapus akunnya sendiri (REQ-USER-8).
- Akun admin tidak bisa dihapus oleh sesama admin; reset password hanya untuk akun kasir.
- Akun kasir yang masih memiliki riwayat transaksi tidak dapat dihapus karena `transactions.user_id` bersifat `NOT NULL ON DELETE RESTRICT`.
- Daftar dan pencarian pengguna dapat dibaca admin lewat RLS tabel `users`.

## Fungsi RPC Database

| Fungsi | Akses | Keterangan |
|---|---|---|
| `create_transaction(p_metode, p_items)` | Login | Simpan transaksi, kurangi stok, catat cashflow masuk secara atomik |
| `void_transaction(p_id)` | Admin | Batalkan transaksi, kembalikan stok, catat cashflow keluar |
| `is_admin()` | Login | Cek peran pengguna saat ini |
| `is_username_available(p_username)` | Publik/anon | Cek username belum dipakai saat register |
| `cashflow_summary(p_start, p_end)` | Admin | Total pemasukan, pengeluaran, saldo; default bulan berjalan |
| `report_summary(p_start, p_end)` | Admin | Total penjualan, jumlah transaksi, total harga beli, laba kotor |
| `report_top_products(p_start, p_end, p_limit)` | Admin | Produk terlaris berdasarkan unit terjual (default 5) |
| `report_sales_chart(p_month)` | Admin | Total penjualan per hari untuk grafik batang satu bulan |

Catatan:
- Tanggal pada laporan memakai zona waktu `Asia/Jakarta`.
- `p_end` boleh `NULL` untuk laporan harian; `p_start`/`p_end` keduanya `NULL` memakai hari ini.
- Untuk transaksi tunai, aplikasi menghitung kembalian dari `total` yang dikembalikan/dihitung server dan menolak pembayaran bila uang diterima kurang dari total (REQ-TRX-7).

## Seed Akun Admin dan Kategori Awal

Jalankan `supabase/seed.sql` setelah membuat akun admin di dashboard Supabase:

- Authentication > Users > Add user > Create new user
- Email: `NDFBIKESADM12@gmail.com`
- Password: minimal 8 karakter
- Centang **Auto Confirm User**

Seed akan menjadikan akun tersebut admin dan menambahkan kategori awal Sepeda, Sparepart, dan Aksesori.

## Keamanan

- Service role key dan password database tidak boleh masuk repo. Simpan di file `.env` (sudah diabaikan oleh `.gitignore`).
- RLS adalah penjaga akses utama; menyembunyikan menu di aplikasi saja tidak cukup.
- Password dikelola oleh Supabase Auth; kolom `users.password_hash` hanya menyimpan hash dari `auth.users.encrypted_password`, bukan password asli.

## Progress Mingguan

| Minggu | Progress |
|---|---|
| 1 | Skema database, fungsi transaksi, RLS, bucket foto |
| 2 | Penyempurnaan auth (cek username, password min. 8, proteksi akun sendiri), Edge Function manajemen pengguna, RPC laporan dan ringkasan cashflow, index pencarian |
