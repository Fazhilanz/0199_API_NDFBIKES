// =====================================================================
// Edge Function: admin-users
// Acuan SRS NDFBIKES v0.2: REQ-USER-1 s/d REQ-USER-8
//
// Hanya admin yang boleh memanggil fungsi ini. Operasi tambah akun,
// reset password, dan hapus akun memakai service role key karena
// membutuhkan Supabase Admin Auth API.
//
// Body JSON (POST):
//   { "action": "create", "nama": "...", "username": "...", "password": "...", "role": "kasir" }
//   { "action": "update", "id": "<uuid>", "nama": "...", "username": "...", "role": "admin" }
//   { "action": "reset_password", "id": "<uuid>", "password": "..." }
//   { "action": "delete", "id": "<uuid>" }
// =====================================================================

  import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const USERNAME_RE = /^[a-z0-9._-]{1,50}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function normalizeNama(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

function normalizeUsername(value: unknown): string {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function normalizeRole(value: unknown): "admin" | "kasir" | null {
  return value === "admin" || value === "kasir" ? value : null;
}

function emailForUsername(username: string, domain: string): string {
  return `${username}@${domain}`;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Metode tidak diizinkan" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const emailDomain = Deno.env.get("USER_EMAIL_DOMAIN") ?? "ndfbikes.app";

    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return json({ error: "Konfigurasi server belum lengkap" }, 500);
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return json({ error: "Belum login" }, 401);
    }

    // Verifikasi JWT pemanggil lalu pastikan perannya admin.
    const callerClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: `Bearer ${token}` } },
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: authData, error: authError } = await callerClient.auth.getUser(token);
    if (authError || !authData.user) {
      return json({ error: "Sesi tidak valid atau sudah berakhir" }, 401);
    }

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: caller, error: callerError } = await admin
      .from("users")
      .select("id, role")
      .eq("id", authData.user.id)
      .maybeSingle();

    if (callerError || !caller || caller.role !== "admin") {
      return json({ error: "Hanya admin yang boleh mengelola pengguna" }, 403);
    }

    const body = await req.json().catch(() => null) as Record<string, unknown> | null;
    if (!body || typeof body.action !== "string") {
      return json({ error: "Format permintaan tidak valid" }, 400);
    }

    const action = body.action;
    const callerId = authData.user.id as string;

    // ---------------------------------------------------------------
    // Tambah akun dengan peran admin/kasir (REQ-USER-2)
    // ---------------------------------------------------------------
    if (action === "create") {
      const nama = normalizeNama(body.nama);
      const username = normalizeUsername(body.username);
      const password = typeof body.password === "string" ? body.password : "";
      const role = normalizeRole(body.role);

      if (!nama || nama.length > 100) {
        return json({ error: "Nama wajib diisi (maksimal 100 karakter)" }, 400);
      }
      if (!USERNAME_RE.test(username)) {
        return json({ error: "Username hanya boleh huruf kecil, angka, titik, minus, dan garis bawah (maksimal 50 karakter)" }, 400);
      }
      if (password.length < 8) {
        return json({ error: "Password minimal 8 karakter" }, 400);
      }
      if (!role) {
        return json({ error: "Peran harus admin atau kasir" }, 400);
      }

      const { data: existing, error: existingError } = await admin
        .from("users")
        .select("id")
        .eq("username", username)
        .maybeSingle();
      if (existingError) {
        return json({ error: "Gagal memeriksa username" }, 500);
      }
      if (existing) {
        return json({ error: "Username sudah dipakai" }, 409);
      }

      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email: emailForUsername(username, emailDomain),
        password,
        email_confirm: true,
        user_metadata: { nama, username },
      });

      if (createError || !created.user) {
        const duplicate = createError?.message?.toLowerCase().includes("already");
        return json(
          { error: duplicate ? "Username sudah dipakai" : (createError?.message ?? "Gagal membuat akun") },
          duplicate ? 409 : 400,
        );
      }

      const { error: profileError } = await admin
        .from("users")
        .update({ nama, username, role })
        .eq("id", created.user.id);

      if (profileError) {
        await admin.auth.admin.deleteUser(created.user.id);
        return json({ error: "Gagal menyimpan profil pengguna" }, 500);
      }

      return json(
        {
          message: "Akun berhasil dibuat",
          user: { id: created.user.id, nama, username, role },
        },
        201,
      );
    }

    // Semua aksi selain create membutuhkan id target yang valid.
    const targetId = typeof body.id === "string" ? body.id : "";
    if (!UUID_RE.test(targetId)) {
      return json({ error: "ID pengguna tidak valid" }, 400);
    }

    // Admin tidak boleh mengubah/menghapus akunnya sendiri (REQ-USER-8).
    if (targetId === callerId) {
      return json({ error: "Admin tidak bisa mengubah atau menghapus akunnya sendiri" }, 403);
    }

    const { data: target, error: targetError } = await admin
      .from("users")
      .select("id, nama, username, role")
      .eq("id", targetId)
      .maybeSingle();

    if (targetError) {
      return json({ error: "Gagal mengambil data pengguna" }, 500);
    }
    if (!target) {
      return json({ error: "Pengguna tidak ditemukan" }, 404);
    }

    // ---------------------------------------------------------------
    // Ubah nama, username, dan/atau peran akun lain (REQ-USER-3)
    // ---------------------------------------------------------------
    if (action === "update") {
      const nama = body.nama === undefined ? target.nama : normalizeNama(body.nama);
      const username = body.username === undefined
        ? target.username
        : normalizeUsername(body.username);
      const role = body.role === undefined ? target.role : normalizeRole(body.role);

      if (!nama || nama.length > 100) {
        return json({ error: "Nama wajib diisi (maksimal 100 karakter)" }, 400);
      }
      if (!USERNAME_RE.test(username)) {
        return json({ error: "Username hanya boleh huruf kecil, angka, titik, minus, dan garis bawah (maksimal 50 karakter)" }, 400);
      }
      if (!role) {
        return json({ error: "Peran harus admin atau kasir" }, 400);
      }

      const { data: duplicate, error: duplicateError } = await admin
        .from("users")
        .select("id")
        .eq("username", username)
        .neq("id", targetId)
        .maybeSingle();
      if (duplicateError) {
        return json({ error: "Gagal memeriksa username" }, 500);
      }
      if (duplicate) {
        return json({ error: "Username sudah dipakai" }, 409);
      }

      const usernameChanged = username !== target.username;
      const authPatch: {
        email?: string;
        email_confirm?: boolean;
        user_metadata: { nama: string; username: string };
      } = { user_metadata: { nama, username } };
      if (usernameChanged) {
        authPatch.email = emailForUsername(username, emailDomain);
        authPatch.email_confirm = true;
      }

      const { error: authUpdateError } = await admin.auth.admin.updateUserById(targetId, authPatch);
      if (authUpdateError) {
        return json({ error: "Gagal memperbarui akun Auth: " + authUpdateError.message }, 400);
      }

      const { error: updateError } = await admin
        .from("users")
        .update({ nama, username, role })
        .eq("id", targetId);

      if (updateError) {
        // Kembalikan data Auth bila pembaruan profil gagal.
        const rollbackPatch: {
          email?: string;
          email_confirm?: boolean;
          user_metadata: { nama: string; username: string };
        } = { user_metadata: { nama: target.nama, username: target.username } };
        if (usernameChanged) {
          rollbackPatch.email = emailForUsername(target.username, emailDomain);
          rollbackPatch.email_confirm = true;
        }
        await admin.auth.admin.updateUserById(targetId, rollbackPatch);
        return json({ error: "Gagal memperbarui profil pengguna" }, 500);
      }

      return json({
        message: "Pengguna berhasil diperbarui",
        user: { id: targetId, nama, username, role },
      });
    }

    // ---------------------------------------------------------------
    // Reset password akun kasir (REQ-USER-4)
    // ---------------------------------------------------------------
    if (action === "reset_password") {
      const password = typeof body.password === "string" ? body.password : "";
      if (password.length < 8) {
        return json({ error: "Password minimal 8 karakter" }, 400);
      }
      if (target.role !== "kasir") {
        return json({ error: "Reset password hanya untuk akun kasir" }, 403);
      }

      const { error: resetError } = await admin.auth.admin.updateUserById(targetId, {
        password,
        email_confirm: true,
      });
      if (resetError) {
        return json({ error: "Gagal mereset password: " + resetError.message }, 500);
      }

      return json({ message: "Password berhasil direset" });
    }

    // ---------------------------------------------------------------
    // Hapus akun kasir (REQ-USER-5)
    // ---------------------------------------------------------------
    if (action === "delete") {
      if (target.role === "admin") {
        return json({ error: "Akun admin tidak bisa dihapus oleh sesama admin" }, 403);
      }

      // transactions.user_id bersifat NOT NULL dengan ON DELETE RESTRICT
      // sesuai Kamus Data SRS, jadi kasir yang punya riwayat transaksi
      // tidak bisa dihapus.
      const { count, error: countError } = await admin
        .from("transactions")
        .select("id", { count: "exact", head: true })
        .eq("user_id", targetId);
      if (countError) {
        return json({ error: "Gagal memeriksa riwayat transaksi pengguna" }, 500);
      }
      if ((count ?? 0) > 0) {
        return json({ error: "Akun kasir masih memiliki riwayat transaksi sehingga tidak dapat dihapus" }, 409);
      }

      const { error: deleteError } = await admin.auth.admin.deleteUser(targetId);
      if (deleteError) {
        return json({ error: "Gagal menghapus pengguna: " + deleteError.message }, 500);
      }

      return json({ message: "Pengguna berhasil dihapus" });
    }

    return json({ error: "Aksi tidak dikenal" }, 400);
  } catch (error) {
    console.error("admin-users error:", error);
    return json({ error: "Terjadi kesalahan pada server" }, 500);
  }
});
