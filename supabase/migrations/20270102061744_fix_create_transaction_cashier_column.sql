CREATE OR REPLACE FUNCTION public.create_transaction(
  p_metode public.payment_method,
  p_items jsonb
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_nama_kasir varchar(100);
  v_trx_id uuid;
  v_nomor varchar(50);
  v_total bigint := 0;
  v_prod public.products%rowtype;
  v_keterangan text;
  r record;
BEGIN
  -- Validasi login
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Belum login';
  END IF;

  SELECT nama
  INTO v_nama_kasir
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND OR v_nama_kasir IS NULL THEN
    RAISE EXCEPTION 'Akun tidak ditemukan';
  END IF;

  -- Validasi keranjang
  IF p_items IS NULL
     OR jsonb_typeof(p_items) <> 'array'
     OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Keranjang kosong';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_items) x
    WHERE (x ->> 'product_id') IS NULL
       OR COALESCE((x ->> 'jumlah')::int, 0) <= 0
  ) THEN
    RAISE EXCEPTION 'Data item tidak valid';
  END IF;

  -- Tahap 1: kunci produk, cek stok, hitung total
  FOR r IN
    SELECT
      (x ->> 'product_id')::uuid AS pid,
      SUM((x ->> 'jumlah')::int)::int AS qty
    FROM jsonb_array_elements(p_items) x
    GROUP BY 1
    ORDER BY 1
  LOOP
    SELECT *
    INTO v_prod
    FROM public.products
    WHERE id = r.pid
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan';
    END IF;

    IF v_prod.stok < r.qty THEN
      RAISE EXCEPTION 'Stok tidak cukup untuk produk %', v_prod.nama;
    END IF;

    v_total := v_total + v_prod.harga_jual * r.qty;
  END LOOP;

  -- Tahap 2: buat nomor transaksi
  v_nomor := 'TRX-' ||
    to_char(now() AT TIME ZONE 'Asia/Jakarta', 'YYYYMMDD')
    || '-' ||
    lpad(nextval('public.trx_number_seq')::text, 5, '0');

  -- Tahap 3: simpan transaksi
  -- nama_kasir tidak dimasukkan karena kolom tersebut tidak tersedia
  INSERT INTO public.transactions (
    nomor_transaksi,
    user_id,
    metode_bayar,
    total
  )
  VALUES (
    v_nomor,
    v_uid,
    p_metode,
    v_total
  )
  RETURNING id INTO v_trx_id;

  -- Tahap 4: simpan detail produk dan kurangi stok
  FOR r IN
    SELECT
      (x ->> 'product_id')::uuid AS pid,
      SUM((x ->> 'jumlah')::int)::int AS qty
    FROM jsonb_array_elements(p_items) x
    GROUP BY 1
    ORDER BY 1
  LOOP
    SELECT *
    INTO v_prod
    FROM public.products
    WHERE id = r.pid;

    INSERT INTO public.transaction_items (
      transaction_id,
      product_id,
      nama_produk,
      harga_beli,
      harga_jual,
      jumlah
    )
    VALUES (
      v_trx_id,
      v_prod.id,
      v_prod.nama,
      v_prod.harga_beli,
      v_prod.harga_jual,
      r.qty
    );

    UPDATE public.products
    SET stok = stok - r.qty
    WHERE id = r.pid;
  END LOOP;

  -- Tahap 5: susun keterangan berdasarkan nama produk
  SELECT string_agg(
    format('%s x%s', ti.nama_produk, ti.jumlah),
    ', ' ORDER BY ti.nama_produk
  )
  INTO v_keterangan
  FROM public.transaction_items ti
  WHERE ti.transaction_id = v_trx_id;

  -- Tahap 6: catat pemasukan otomatis
  INSERT INTO public.cashflow (
    jenis,
    nominal,
    tanggal,
    keterangan,
    transaction_id
  )
  VALUES (
    'masuk',
    v_total,
    (now() AT TIME ZONE 'Asia/Jakarta')::date,
    'Penjualan: ' || v_keterangan || ' (' || v_nomor || ')',
    v_trx_id
  );

  RETURN v_trx_id;
END;
$$;
