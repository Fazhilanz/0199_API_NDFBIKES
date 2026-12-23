-- =====================================================================
-- Migrasi 4: penyempurnaan autentikasi dan manajemen pengguna
-- Acuan: SRS NDFBIKES v0.2 (REQ-AUTH-2, REQ-AUTH-3, REQ-USER-8)
-- =====================================================================

-- ---------- Normalisasi profil saat akun Auth dibuat ----------
-- Username disimpan huruf kecil dan tanpa spasi di tepi. Peran tetap
-- selalu 'kasir' (REQ-AUTH-4). Duplikat username menghasilkan pesan yang
-- lebih jelas untuk diteruskan aplikasi (REQ-AUTH-2).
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
    insert into public.users (id, nama, username, role)
    values (new.id, v_nama, v_username, 'kasir');
  exception
    when unique_violation then
      raise exception 'Username sudah dipakai' using errcode = '23505';
  end;

  return new;
end $$;

-- ---------- Cek ketersediaan username sebelum register ----------
-- Dapat dipanggil tanpa login agar layar Register bisa menampilkan
-- pesan kesalahan yang jelas (REQ-AUTH-2).
create or replace function public.is_username_available(p_username text)
returns boolean
language sql stable security definer set search_path = public as $$
  with normalized as (
    select lower(btrim(coalesce(p_username, ''))) as username
  )
  select n.username ~ '^[a-z0-9._-]{1,50}$'
     and not exists (
       select 1 from public.users u where u.username = n.username
     )
  from normalized n;
$$;

revoke all on function public.is_username_available(text) from public;
grant execute on function public.is_username_available(text) to anon, authenticated;

-- ---------- Admin tidak boleh mengubah akunnya sendiri (REQ-USER-8) ----------
drop policy if exists users_update_admin on public.users;
create policy users_update_admin on public.users
  for update to authenticated
  using (public.is_admin() and id <> auth.uid())
  with check (public.is_admin() and id <> auth.uid());
