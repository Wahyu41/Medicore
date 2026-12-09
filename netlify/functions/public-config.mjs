export default async () => {
  const supabaseUrl = process.env.SUPABASE_URL || "";
  const supabaseAnonKey = process.env.SUPABASE_ANON_KEY || "";
  if (!supabaseUrl || !supabaseAnonKey) {
    return Response.json({ error: "Supabase configuration is missing" }, { status: 503 });
  }
  return Response.json(
    { supabaseUrl, supabaseAnonKey },
    { headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" } }
  );
};
