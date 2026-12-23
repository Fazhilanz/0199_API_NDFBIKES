-- =====================================================================
-- Data awal. Jalankan SETELAH akun admin dibuat di dashboard:
--   Authentication > Users > Add user > Create new user
--   Email    : admin@ndfbikes.app
--   Password : (minimal 8 karakter, simpan baik-baik)
--   Centang  : Auto Confirm User
-- =====================================================================

-- Jadikan akun tersebut admin (trigger awalnya membuatnya sebagai kasir)
update public.users
   set role = 'admin', nama = 'Admin NDFBIKES'
 where username = 'admin';

-- Kategori awal (opsional, selanjutnya dikelola admin dari aplikasi)
insert into public.categories (nama) values ('Sepeda'), ('Sparepart'), ('Aksesori')
on conflict (nama) do nothing;
