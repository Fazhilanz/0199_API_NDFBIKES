import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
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

    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return json({ error: "Konfigurasi server belum lengkap" }, 500);
    }

    const body = await req.json().catch(() => null);

    const username =
      typeof body?.username === "string"
        ? body.username.trim().toLowerCase()
        : "";

    const password =
      typeof body?.password === "string"
        ? body.password
        : "";

    if (!username || !password) {
      return json({ error: "Username dan password wajib diisi" }, 400);
    }

    // Client khusus untuk membaca data pengguna.
    // Service role hanya digunakan di sisi server.
    const adminClient = createClient(
      supabaseUrl,
      serviceRoleKey,
      {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
        },
      },
    );

    // Cari profil berdasarkan username.
    const { data: profile, error: profileError } =
      await adminClient
        .from("users")
        .select("id, role")
        .eq("username", username)
        .maybeSingle();

    if (profileError || !profile) {
      return json({ error: "Username atau password salah" }, 401);
    }

    // Ambil email akun Auth berdasarkan ID profil.
    const { data: authUser, error: authUserError } =
      await adminClient.auth.admin.getUserById(profile.id);

    if (authUserError || !authUser.user?.email) {
      return json({ error: "Username atau password salah" }, 401);
    }

    // Verifikasi password melalui Supabase Auth.
    const authClient = createClient(
      supabaseUrl,
      anonKey,
      {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
        },
      },
    );

    const { data: loginData, error: loginError } =
      await authClient.auth.signInWithPassword({
        email: authUser.user.email,
        password,
      });

    if (loginError || !loginData.session) {
      return json({ error: "Username atau password salah" }, 401);
    }

    // Kirim sesi dan role kepada aplikasi Android.
    return json({
      message: "Login berhasil",
      access_token: loginData.session.access_token,
      refresh_token: loginData.session.refresh_token,
      expires_in: loginData.session.expires_in,
      token_type: loginData.session.token_type,
      user: {
        id: profile.id,
        username,
        role: profile.role,
      },
    });
  } catch (error) {
    console.error("username-login error:", error);
    return json({ error: "Terjadi kesalahan pada server" }, 500);
  }
});
