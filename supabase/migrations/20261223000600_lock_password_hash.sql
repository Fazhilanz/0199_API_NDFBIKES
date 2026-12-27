-- =====================================================================
-- Migrasi 7: kolom password_hash tidak boleh dibaca dari aplikasi
-- Kolom tetap ada (sesuai Kamus Data), tetapi hanya bisa dibaca oleh
-- backend (service role / fungsi di database). Tanpa ini, admin bisa
-- membaca hash password semua pengguna lewat API, dan tiap pengguna bisa
-- membaca hash miliknya sendiri (bertentangan dengan SRS 5.3).
--
-- Konsekuensi untuk aplikasi Android: query tabel users harus menyebut
-- kolomnya satu per satu (id, nama, username, role, created_at),
-- tidak boleh select("*").
-- =====================================================================

revoke select on public.users from anon, authenticated;
grant  select (id, nama, username, role, created_at) on public.users to authenticated;
