const json = (body, status = 200) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" } });

const crisisPattern = /(bunuh diri|mengakhiri hidup|ingin mati|pengen mati|menyakiti diri|melukai diri|self.?harm|nyilet|tidak ingin hidup|gak mau hidup|nggak mau hidup)/i;

export default async (request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authHeader = request.headers.get("authorization") || "";
  const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7) : "";
  if (!token) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = process.env.SUPABASE_URL;
  const anonKey = process.env.SUPABASE_ANON_KEY;
  if (!supabaseUrl || !anonKey) return json({ error: "Service is not configured" }, 503);

  let payload;
  try { payload = await request.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const message = typeof payload.message === "string" ? payload.message.trim() : "";
  if (!message || message.length > 4000) return json({ error: "Message must be 1–4000 characters" }, 400);

  // Verify the caller's JWT with Supabase Auth; do not trust role or user ID from the browser.
  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${token}` }
  });
  if (!userResponse.ok) return json({ error: "Unauthorized" }, 401);
  const user = await userResponse.json();

  const profileResponse = await fetch(
    `${supabaseUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(user.id)}&select=role`,
    { headers: { apikey: anonKey, Authorization: `Bearer ${token}` } }
  );
  if (!profileResponse.ok) return json({ error: "Unable to verify account role" }, 403);
  const profiles = await profileResponse.json();
  if (!profiles[0] || profiles[0].role !== "patient") return json({ error: "Kora is available to patient accounts only" }, 403);

  if (crisisPattern.test(message)) {
    return json({
      reply: "Terima kasih sudah menceritakan ini. Keselamatanmu yang paling penting. Kora bukan layanan darurat dan tidak dapat memantau keselamatanmu secara langsung. Jika kamu merasa mungkin menyakiti diri atau berada dalam bahaya sekarang, segera hubungi layanan darurat setempat atau pergi ke IGD terdekat. Jika memungkinkan, hubungi orang tepercaya agar menemanimu sekarang. Apakah kamu sedang berada dalam bahaya langsung saat ini?"
    });
  }

  const apiKey = process.env.KORA_API_KEY;
  const model = process.env.KORA_MODEL;
  const endpoint = process.env.KORA_CHAT_COMPLETIONS_URL || "https://api.openai.com/v1/chat/completions";
  if (!apiKey || !model) return json({ error: "Kora AI provider is not configured" }, 503);

  const history = Array.isArray(payload.history) ? payload.history.slice(-8) : [];
  const safeHistory = history
    .filter((item) => item && ["user", "assistant"].includes(item.role) && typeof item.content === "string")
    .map((item) => ({ role: item.role, content: item.content.slice(0, 2000) }));

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 20000);
  try {
    const aiResponse = await fetch(endpoint, {
      method: "POST",
      signal: controller.signal,
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${apiKey}` },
      body: JSON.stringify({
        model,
        temperature: 0.5,
        max_tokens: 500,
        messages: [
          {
            role: "system",
            content: "Kamu adalah Kora, pendamping percakapan kesejahteraan emosional yang empatik dalam Bahasa Indonesia. Kamu bukan dokter, psikolog, alat diagnosis, atau layanan darurat. Jangan mendiagnosis, meresepkan obat, menyarankan menghentikan obat, atau mengklaim menggantikan profesional. Dengarkan, validasi perasaan, ajukan satu pertanyaan lembut, dan sarankan dukungan profesional bila sesuai. Untuk risiko bunuh diri/menyakiti diri, prioritaskan keselamatan, dorong menghubungi layanan darurat setempat/IGD dan orang tepercaya yang dapat hadir. Jangan menjanjikan kerahasiaan absolut."
          },
          ...safeHistory,
          { role: "user", content: message }
        ]
      })
    });
    if (!aiResponse.ok) return json({ error: "Kora AI is temporarily unavailable" }, 502);
    const result = await aiResponse.json();
    const reply = result?.choices?.[0]?.message?.content;
    if (typeof reply !== "string" || !reply.trim()) return json({ error: "Empty response from AI provider" }, 502);
    return json({ reply: reply.slice(0, 6000) });
  } catch {
    return json({ error: "Kora AI request timed out or failed" }, 502);
  } finally {
    clearTimeout(timeout);
  }
};
export const config = { path: "/api/kora" };
