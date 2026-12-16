# Vampir Köylü — Netlify + Supabase

Bu proje 8–12 kişilik, oda kurucusunun başlattığı, süreli turlara sahip çevrimiçi oyun için başlangıç sürümüdür.

## 1) Supabase kurulumu
1. https://supabase.com adresinde ücretsiz bir proje oluştur.
2. Sol menüden **SQL Editor → New query** aç.
3. `supabase/schema.sql` dosyasının tamamını yapıştırıp **Run** de.
4. **Project Settings → API** bölümünden Project URL ve publishable key (eski projelerde anon key) değerlerini al.
5. Supabase → Authentication → URL Configuration bölümünde yerel adresi ve Netlify adresini Redirect URLs listesine ekle. Örn. `http://localhost:5173/**` ve `https://SITEN.netlify.app/**`.
6. Authentication → Providers → Email bölümünde e-posta doğrulama ayarlarını kontrol et.

## 2) Bilgisayarda çalıştırma
1. ZIP'i çıkar.
2. `.env.example` dosyasını `.env` olarak kopyala.
3. `.env` içindeki `VITE_SUPABASE_URL` ve `VITE_SUPABASE_ANON_KEY` alanlarını doldur.
4. Terminali proje klasöründe açıp çalıştır:
   ```bash
   npm install
   npm run dev
   ```
5. Terminalde verilen yerel adresi aç.

## 3) Netlify yayını
1. Projeyi GitHub'a yükle.
2. Netlify → Add new site → Import an existing project ile GitHub deposunu seç.
3. Build command: `npm run build`; Publish directory: `dist`.
4. Site configuration → Environment variables bölümüne iki değişkeni ekle:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_ANON_KEY`
5. Deploys → Trigger deploy → Deploy site.

## Oyun ayarları
- Lobi kapasitesi: 8–12 kişi.
- Odayı kuran kişi başlatır.
- Gece 90 saniye, gündüz 180 saniye.
- Roller: vampir, köylü, dedektif, doktor, cadı, avcı.
- Odalar oda koduyla katılınabilir; kodu paylaşan herkes katılabilir.

## Önemli MVP notları
Bu ilk çalışan iskelet; kapsamlı oyun sürümünden önce aşağıdaki noktalar tamamlanmalı:
- Cadı iksirleri ve avcı elenme hamlesi için özel aksiyon ekranları/kuralları.
- Beraberlikte oylama kuralı ve oy kullanmayan oyuncu politikası.
- Oyun sonunda rollerin tamamını gösteren sonuç ekranı.
- Oda keşif ekranı (RPC hazır; arayüzde henüz listeye bağlanmadı).
- Zaman aşımı otomasyonu: bu MVP'de süre dolunca oda kurucusu “Aşamayı ilerlet” düğmesine basar. Tam otomatik geçiş için Supabase Cron/Edge Function eklenmeli.
- Dedektif sonucu RPC cevabında döner; arayüzde özel bildirim alanı henüz eklenmedi.

Güvenlik: Tarayıcıya yalnızca Supabase publishable/anon anahtarını koy. `service_role` anahtarını asla Netlify ortam değişkenlerine `VITE_` ile ekleme veya istemciye gönderme.
