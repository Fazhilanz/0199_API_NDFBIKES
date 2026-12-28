gini lhoo dekripsi mengenai progrees tiap minggunya di tambahkan kesini :&#x20;

# NDFBIKES Backend

Backend aplikasi **NDFBIKES (POS Toko Sepeda)** menggunakan Supabase sebagai layanan backend yang mencakup PostgreSQL Database, Authentication, Storage, dan Edge Functions.



Repository ini berisi konfigurasi database, migration, fungsi transaksi dan laporan, aturan keamanan, Edge Function untuk manajemen pengguna, serta data awal aplikasi.



Pengembangan backend mengacu pada **SRS NDFBIKES v0.2**.

## Teknologi yang Digunakan

- **Supabase PostgreSQL** — Database utama aplikasi.
- **Supabase Auth** — Autentikasi pengguna dan pengelolaan sesi.
- **Supabase Storage** — Penyimpanan foto produk.
- **Supabase Edge Functions** — Pengelolaan akun pengguna oleh Admin.
- **SQL** — Pembuatan tabel, fungsi database, trigger, dan kebijakan akses.
- **TypeScript** — Implementasi Edge Function.

## Struktur Repository

| Berkas                                                       | Fungsi                                                              |
| ------------------------------------------------------------ | ------------------------------------------------------------------- |
| `supabase/migrations/20261223000000_init_schema.sql`         | Pembuatan tabel, constraint, index, dan trigger.                    |
| `supabase/migrations/20261223000100_functions.sql`           | Fungsi transaksi, pembatalan transaksi, dan pemeriksaan Admin.      |
| `supabase/migrations/20261223000200_rls_and_storage.sql`     | Konfigurasi RLS dan bucket foto produk.                             |
| `supabase/migrations/20261223000300_auth_hardening.sql`      | Normalisasi username, pengecekan username, dan proteksi akun Admin. |
| `supabase/migrations/20261223000400_reports_and_indexes.sql` | Fungsi laporan, ringkasan cashflow, dan index tambahan.             |
| `supabase/migrations/20261223000500_align_kamus_data.sql`    | Penyelarasan struktur database dengan Kamus Data SRS.               |
| `supabase/migrations/20261223000600_*.sql`                   | Migration lanjutan.                                                 |
| `supabase/functions/admin-users/index.ts`                    | Edge Function untuk manajemen akun pengguna oleh Admin.             |
| `supabase/seed.sql`                                          | Data awal dan pengaturan akun Admin.                                |

## Struktur Database

Database NDFBIKES menggunakan enam tabel utama:

| Tabel               | Keterangan                                                         |
| ------------------- | ------------------------------------------------------------------ |
| `users`             | Menyimpan informasi pengguna, username, dan role Admin atau Kasir. |
| `categories`        | Menyimpan kategori produk.                                         |
| `products_items`    | Menyimpan informasi produk dan stok.                               |
| `transactions`      | Menyimpan data transaksi penjualan.                                |
| `transaction_items` | Menyimpan detail produk pada setiap transaksi.                     |
| `cashflow`          | Menyimpan catatan pemasukan dan pengeluaran.                       |

Beberapa ketentuan struktur database:

- `users.password_hash` menyimpan hash password dari Supabase Auth, bukan password asli.
- `transactions.user_id` menggunakan `NOT NULL` dan `ON DELETE RESTRICT`.
- Nama kasir diperoleh melalui relasi tabel `users`.
- `cashflow.keterangan` bersifat nullable.
- `cashflow.tanggal` diisi oleh aplikasi atau fungsi transaksi.

## Autentikasi dan Hak Akses

Sistem autentikasi menggunakan Supabase Auth dengan mekanisme username dan email internal.



Ketentuan autentikasi:

- Username dikonversi menjadi email internal dengan format `<username>@<USER_EMAIL_DOMAIN>`.
- Domain email default menggunakan `ndfbikes.app`.
- Metadata registrasi berisi `nama` dan `username`.
- Trigger `handle_new_user` membuat profil pengguna secara otomatis dengan role awal `kasir`.
- Username dinormalisasi menjadi huruf kecil dan tidak memiliki spasi di bagian tepi.
- Password minimal 8 karakter.
- RPC `is_username_available(p_username)` digunakan untuk memeriksa ketersediaan username.
- Logout dilakukan dengan menghapus sesi autentikasi pada aplikasi.

### Role Pengguna

- **Admin:** Memiliki hak akses untuk mengelola data dan fitur administratif.
- **Kasir:** Memiliki hak akses sesuai kebutuhan operasional transaksi.

### Row Level Security (RLS)

Row Level Security diterapkan pada seluruh tabel untuk membatasi akses berdasarkan identitas dan peran pengguna.



Fungsi `public.is_admin()` digunakan untuk memeriksa apakah pengguna yang sedang login memiliki role Admin.

## Fungsi Database (RPC)

| Fungsi                                         | Hak Akses   | Keterangan                                                                  |
| ---------------------------------------------- | ----------- | --------------------------------------------------------------------------- |
| `create_transaction(p_metode, p_items)`        | Login       | Menyimpan transaksi, mengurangi stok, dan mencatat pemasukan secara atomik. |
| `void_transaction(p_id)`                       | Admin       | Membatalkan transaksi, mengembalikan stok, dan mencatat pengeluaran.        |
| `is_admin()`                                   | Login       | Memeriksa role Admin pengguna saat ini.                                     |
| `is_username_available(p_username)`            | Publik/Anon | Memeriksa ketersediaan username.                                            |
| `cashflow_summary(p_start, p_end)`             | Admin       | Menghitung pemasukan, pengeluaran, dan saldo.                               |
| `report_summary(p_start, p_end)`               | Admin       | Menghasilkan ringkasan penjualan dan laba kotor.                            |
| `report_top_products(p_start, p_end, p_limit)` | Admin       | Menghasilkan daftar produk terlaris.                                        |
| `report_sales_chart(p_month)`                  | Admin       | Menghasilkan data penjualan harian untuk grafik bulanan.                    |

**Ketentuan laporan dan transaksi:**

- Perhitungan tanggal laporan menggunakan zona waktu `Asia/Jakarta`.
- Parameter `p_end` dapat bernilai `NULL`.
- Jika `p_start` dan `p_end` bernilai `NULL`, laporan menggunakan tanggal hari ini.
- Untuk transaksi tunai, server memvalidasi kecukupan pembayaran dan menyediakan total transaksi sebagai dasar perhitungan kembalian.

## Supabase Storage

Penyimpanan foto produk menggunakan bucket:



`product-photos`



Kebijakan akses Storage:

- Foto produk dapat dibaca secara publik.
- Upload foto hanya diperbolehkan untuk Admin yang terautentikasi.
- Perubahan foto hanya diperbolehkan untuk Admin yang terautentikasi.
- Penghapusan foto hanya diperbolehkan untuk Admin yang terautentikasi.

## Edge Function Manajemen Pengguna

Edge Function `admin-users` digunakan untuk mengelola akun pengguna melalui operasi berikut:

| Operasi          | Keterangan                          |
| ---------------- | ----------------------------------- |
| `create`         | Membuat akun Kasir.                 |
| `update`         | Mengubah informasi akun pengguna.   |
| `reset_password` | Mengatur ulang password akun Kasir. |
| `delete`         | Menghapus akun Kasir.               |

Ketentuan keamanan:

- Hanya Admin yang dapat menjalankan fungsi ini.
- Admin tidak dapat mengubah atau menghapus akunnya sendiri.
- Akun Admin tidak dapat dihapus oleh Admin lainnya.
- Reset password hanya berlaku untuk akun Kasir.
- Akun Kasir yang masih memiliki riwayat transaksi tidak dapat dihapus.

### Deployment Edge Function
```
npx supabase functions deploy admin-users
```

Function membutuhkan header autentikasi:
```
Authorization: Bearer <access_token_admin>
```

Jika menggunakan domain email internal yang berbeda, atur environment variable `USER_EMAIL_DOMAIN`.

## Instalasi dan Konfigurasi

### Prasyarat

- Node.js 20 atau lebih baru.
- Git.
- Visual Studio Code.
- Docker.
- Akun Supabase.

### Menjalankan Supabase secara Lokal

Jalankan perintah berikut pada terminal repository:
```
npx supabase start
```

Reset database dan jalankan seluruh migration serta seed:
```
npx supabase db reset
```

Menjalankan Edge Function secara lokal:
```
npx supabase functions serve admin-users
```

## Konfigurasi Keamanan

Beberapa ketentuan keamanan yang diterapkan:

- Service Role Key dan password database tidak boleh dimasukkan ke repository.
- Kredensial sensitif disimpan dalam file `.env` yang diabaikan oleh `.gitignore`.
- RLS menjadi lapisan utama pengamanan akses database.
- Pembatasan akses tidak hanya bergantung pada tampilan menu aplikasi.
- Password dikelola oleh Supabase Auth dan tidak disimpan dalam bentuk teks biasa.

## Progress Mingguan (Weekly Progress)

## Progress Mingguan (Weekly Progress)

Berikut adalah linimasa pengembangan backend NDFBIKES berdasarkan tanggal dan riwayat pengerjaan proyek.

### 📅 Minggu 1 (15 Desember 2026 – 20 Desember 2026)

- **Pembuatan skema database:**
  - Menyusun struktur enam tabel utama sesuai kebutuhan sistem POS NDFBIKES.
  - Membuat relasi antar tabel, constraint, index, dan trigger.
  - Menyiapkan struktur penyimpanan data pengguna, kategori, produk, transaksi, detail transaksi, dan cashflow.

- **Implementasi fungsi transaksi:**
  - Membuat fungsi `create_transaction` untuk menyimpan transaksi dan mengurangi stok produk secara atomik.
  - Membuat fungsi `void_transaction` untuk membatalkan transaksi, mengembalikan stok, dan mencatat pengeluaran.

- **Konfigurasi keamanan dan Storage:**
  - Menerapkan Row Level Security (RLS) untuk mengatur hak akses database.
  - Membuat bucket `product-photos` untuk penyimpanan foto produk.
  - Menyiapkan kebijakan akses membaca, mengunggah, mengubah, dan menghapus foto produk.

### 📅 Minggu 2 (22 Desember 2026 – 26 Desember 2026)

- **Penyempurnaan autentikasi dan keamanan:**
  - Mengimplementasikan normalisasi username.
  - Membuat fungsi pengecekan ketersediaan username.
  - Menetapkan ketentuan minimal password 8 karakter.
  - Menambahkan proteksi agar Admin tidak dapat mengubah atau menghapus akun sendiri.

- **Implementasi Edge Function manajemen pengguna:**
  - Membuat Edge Function `admin-users`.
  - Mengimplementasikan operasi pembuatan akun pengguna.
  - Menambahkan fitur perubahan informasi akun.
  - Mengimplementasikan reset password akun Kasir.
  - Menambahkan fitur penghapusan akun dengan validasi hak akses.

- **Implementasi fungsi laporan dan cashflow:**
  - Membuat RPC `cashflow_summary` untuk menghitung pemasukan, pengeluaran, dan saldo.
  - Membuat RPC `report_summary` untuk menghasilkan ringkasan penjualan dan laba kotor.
  - Membuat RPC `report_top_products` untuk memperoleh daftar produk terlaris.
  - Membuat RPC `report_sales_chart` untuk menyediakan data grafik penjualan harian.

- **Optimasi database:**
  - Menambahkan index untuk mengoptimalkan proses pencarian data.
  - Menambahkan index untuk mendukung pengambilan data laporan.

### 📅 Minggu 3 (28 Desember 2026)

- **Integrasi database dengan Supabase Cloud:**
  - Menghubungkan repository backend dengan project Supabase.
  - Menginisialisasi dan mengonfigurasi Supabase CLI.
  - Melakukan deployment migration database ke Supabase Cloud.
  - Memastikan seluruh migration berhasil diterapkan pada database production.

- **Verifikasi database dan keamanan:**
  - Memastikan enam tabel utama tersedia melalui Supabase Table Editor.
  - Memverifikasi penerapan RLS pada seluruh tabel.
  - Memeriksa fungsi database dan kebijakan akses.
  - Memastikan bucket `product-photos` beserta kebijakan Storage telah tersedia.
  - Membuat dan mengonfigurasi akun Admin melalui Supabase Dashboard.

- **Finalisasi konfigurasi backend:**
  - Memeriksa fungsi `is_admin()` untuk validasi role Admin.
  - Memastikan konfigurasi backend Supabase siap digunakan oleh aplikasi Android.

---

**Dokumentasi Proyek:** NDFBIKES  
**Acuan Pengembangan:** SRS NDFBIKES v0.2  
**Backend:** Supabase

**Dokumentasi Proyek:** NDFBIKES\
**Acuan Pengembangan:** SRS NDFBIKES v0.2\
**Backend:** Supabase
