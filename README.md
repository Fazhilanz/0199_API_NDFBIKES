 //NDFBIKES Backend

Backend aplikasi NDFBIKES (POS toko sepeda) memakai **Supabase** (PostgreSQL, Auth, Storage).
Repo ini berisi skema database, fungsi transaksi, dan aturan hak akses.

//Isi

Berkas : Fungsi 

`supabase/migrations/..._init_schema.sql` : Tabel, constraint, trigger 

`supabase/migrations/..._functions.sql` : `create_transaction`, `void_transaction`, `is_admin`

`supabase/migrations/..._rls_and_storage.sql` : Hak akses per peran (RLS) dan bucket foto produk

`supabase/seed.sql` : Data awal dan promosi akun admin 

//Prasyarat

Node.js 20 atau lebih baru, Git, VS Code, dan akun Supabase.

//Keamanan

Service role key dan password database tidak boleh masuk repo. Simpan di file `.env` (sudah diabaikan oleh `.gitignore`).

//Progress mingguan

| Minggu | Progress |
|---|---|
| 1 | Skema database, fungsi transaksi, RLS, bucket foto |
