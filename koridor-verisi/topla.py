"""Türkiye'deki tüm ortalama hız koridorlarını icisleri.gov.tr'den toplar.

Sitede "tüm koridorlar" listesi yok; sorgu ekranı iki ilçe arasındaki rotadaki
koridorları döndürüyor. Bu betik her il merkezini en yakın K il merkeziyle
eşleştirip rotaları sorgular, koridorları kimliğe göre tekilleştirir ve
`ankara-izmir.json` ile aynı biçimde bir JSON üretir.

Site saatte yalnızca ~12 rota sorgusuna izin veriyor ("Servis çağrılırken hata
oluştu"). Bu yüzden betik ilerlemesini bir durum dosyasına yazar; sınıra
takılınca bir saat bekler, süre dolunca durur ve sonraki çalıştırma kaldığı
yerden devam eder. Her pencerede durum ve çıktı dosyası yazılır.

Kullanım:
  python3 topla.py --durum durum.json --cikti turkiye.json [--k 8] [--sure-dk 330]

Yalnızca Python standart kütüphanesi kullanılır (GitHub Actions'ta kurulum gerekmez).
"""
import argparse
import json
import math
import sys
import time
import urllib.parse
import urllib.request

TABAN = 'https://www.icisleri.gov.tr/ISAYWebPart/PolGenControlPointV2'
# Tarayıcı User-Agent'ı olmadan site 500 döndürüyor.
UA = ('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0 Safari/537.36')
R = 6371000


def hav(a, b):
    la1, lo1 = map(math.radians, a)
    la2, lo2 = map(math.radians, b)
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 2 * R * math.asin(math.sqrt(h))


def bearing(a, b):
    la1, lo1 = map(math.radians, a)
    la2, lo2 = map(math.radians, b)
    y = math.sin(lo2 - lo1) * math.cos(la2)
    x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(lo2 - lo1)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def istek(yol, veri=None, deneme=4):
    url = f'{TABAN}/{yol}'
    govde = urllib.parse.urlencode(veri).encode() if veri is not None else None
    for i in range(deneme):
        try:
            req = urllib.request.Request(url, data=govde, headers={
                'User-Agent': UA,
                'Accept': 'application/json, text/javascript, */*; q=0.01',
                'X-Requested-With': 'XMLHttpRequest',
                'Referer': 'https://www.icisleri.gov.tr/iller-arasi-radar-ve-kontrol-noktasi-uygulama-sayilari',
            })
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read().decode('utf-8'))
        except Exception as e:  # ağ hatası, 5xx, bozuk JSON
            if i == deneme - 1:
                raise
            print(f'  ! {yol}: {e} — {5 * (i + 1)} sn sonra tekrar', flush=True)
            time.sleep(5 * (i + 1))


def tr_kucuk(s):
    return s.replace('I', 'ı').replace('İ', 'i').lower().strip()


def merkez_ilce(il, ilceler):
    """İl merkezini temsil eden ilçe: adı 'Merkez' ya da ille aynı olan;
    yoksa (büyükşehirler) ilçelerin ortalama konumuna en yakın olan."""
    for d in ilceler:
        if tr_kucuk(d['Name']) in ('merkez', tr_kucuk(il['Name'])):
            return d
    ort = (sum(d['Latitude'] for d in ilceler) / len(ilceler),
           sum(d['Longitude'] for d in ilceler) / len(ilceler))
    return min(ilceler, key=lambda d: hav((d['Latitude'], d['Longitude']), ort))


def donustur(t):
    """Bakanlığın SpeedTunnel kaydını Corridor.toJson biçimine çevirir."""
    s = (t['startLatY'], t['startLonX'])
    e = (t['endLatY'], t['endLonX'])
    c = [(p['y'], p['x']) for p in (t.get('coordinates') or [])]
    if len(c) < 2:
        c = [s, e]
    if hav(c[0], s) > hav(c[0], e):  # iz bazen çıkıştan girişe geliyor
        c = c[::-1]
    L = sum(hav(c[i], c[i + 1]) for i in range(len(c) - 1))
    acc, j = 0, 1  # giriş yönü: izde girişten ~150 m sonraki noktaya
    while j < len(c) - 1 and acc + hav(c[j - 1], c[j]) < 150:
        acc += hav(c[j - 1], c[j])
        j += 1
    b = bearing(s, c[j])
    tr, acc = [c[0]], 0  # izi ~50 m aralıkla seyrelt
    for i in range(1, len(c)):
        acc += hav(c[i - 1], c[i])
        if acc >= 50 or i == len(c) - 1:
            tr.append(c[i])
            acc = 0
    return {
        'id': f"icisleri-{t['id']}", 'name': ' '.join(t['name'].split()),
        'startLat': s[0], 'startLng': s[1], 'startBearing': round(b, 1),
        'endLat': e[0], 'endLng': e[1], 'limitKmh': t['speedLimit'], 'lengthM': round(L),
        'track': [[round(p[0], 6), round(p[1], 6)] for p in tr],
        # Ek alanlar (Corridor.fromJson bunları yok sayar)
        'source': 'icisleri.gov.tr PolGenControlPointV2/CreateRoute', 'sourceId': t['id'],
        'officialLengthKm': t.get('length'), 'vehicleType': t.get('vehicleType'),
        'activity': t.get('activity'),
    }


# Bakanlık verisinde yönü ters gelen koridorlar (ad Çeltikçi→Bucak, uçlar Bucak→Çeltikçi).
TERS = {1360}


def duzelt(o):
    """Bozuk bakanlık kayıtları: iz uçlar arası mesafeden kısaysa (ör. 2084: iz 7 m,
    uçlar 609 m) iz düz çizgiye çevrilir; 100 m'den kısa koridorlar alınmaz."""
    if o.get('sourceId') in TERS:
        o = {**o, 'startLat': o['endLat'], 'startLng': o['endLng'], 'endLat': o['startLat'],
             'endLng': o['startLng'], 'track': o['track'][::-1]}
        tr = o['track']
        o['startBearing'] = round(bearing(tuple(tr[0]), tuple(tr[min(3, len(tr) - 1)])), 1)
    s, e = (o['startLat'], o['startLng']), (o['endLat'], o['endLng'])
    d = hav(s, e)
    if max(d, o['lengthM']) < 100:
        return None
    if o['lengthM'] < 0.8 * d:
        o = {**o, 'track': [list(s), list(e)], 'lengthM': round(d), 'startBearing': round(bearing(s, e), 1)}
    # İz resmi uzunluktan çok farklıysa (ör. iz otoyolda, koridor eski yolda) işaretle;
    # uygulama bu koridorlarda izden sapmaya daha toleranslı olabilir.
    r = (o.get('officialLengthKm') or 0) * 1000
    o = {**o, 'izSuphe': r >= 3000 and abs(o['lengthM'] - r) > max(0.08 * r, 1500)}
    return o


def kaydet(a, durum):
    with open(a.durum, 'w', encoding='utf-8') as f:
        json.dump(durum, f, ensure_ascii=False, separators=(',', ':'))
    out = sorted(filter(None, map(duzelt, durum['koridorlar'].values())), key=lambda o: o['name'])
    with open(a.cikti, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))


def rota(d1, d2):
    """Geçerli cevapta koridor listesi, site sınırına takılınca None."""
    try:
        r = istek('CreateRoute', {
            'fromLatitude': d1['Latitude'], 'fromLongitude': d1['Longitude'],
            'toLatitude': d2['Latitude'], 'toLongitude': d2['Longitude'],
            'fromDistrictId': d1['Id'], 'toDistrictId': d2['Id'],
        }, deneme=2) or {}
    except Exception as e:
        print(f'  ! istek hatası: {str(e)[:200]}', flush=True)
        return None
    data = r.get('data') or {}
    if r.get('success') is False or not data.get('Coordinates'):
        print(f"  ! geçersiz cevap: {json.dumps(r, ensure_ascii=False)[:200]}", flush=True)
        return None
    return data.get('SpeedTunnels') or []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--durum', required=True, help='İlerleme dosyası (okunur ve yazılır)')
    ap.add_argument('--cikti', required=True, help='Üretilecek koridor JSON dosyası')
    ap.add_argument('--k', type=int, default=8, help='Her il için sorgulanacak en yakın il sayısı')
    ap.add_argument('--bekle', type=float, default=5, help='İstekler arası bekleme (sn)')
    ap.add_argument('--sinir-bekle', type=float, default=3600, help='Sınıra takılınca bekleme (sn)')
    ap.add_argument('--sure-dk', type=float, default=330, help='Bu kadar dakika sonra kaydedip dur')
    ap.add_argument('--mod', choices=['il', 'ilce'], default='il',
                    help='il: il merkezleri arası; ilce: il merkezinden ilçelere')
    ap.add_argument('--min-km', type=float, default=8, help='ilce modunda merkeze bundan yakın ilçeler atlanır')
    ap.add_argument('--oncelik', default='', help='Önce taranacak iller, virgülle (ilce modu)')
    ap.add_argument('--en-fazla-deneme', type=int, default=3,
                    help='Bir rota bu kadar pencerede başarısız olursa atlanır')
    a = ap.parse_args()
    bitis = time.time() + a.sure_dk * 60

    try:
        with open(a.durum, encoding='utf-8') as f:
            durum = json.load(f)
    except FileNotFoundError:
        durum = {}
        # Yeni bir tarama, var olan çıktının üzerine ekler (ör. ilçe taraması).
        try:
            with open(a.cikti, encoding='utf-8') as f:
                durum['koridorlar'] = {o['id']: o for o in json.load(f)}
        except FileNotFoundError:
            pass
    durum.setdefault('koridorlar', {})
    durum.setdefault('tamam', [])
    durum.setdefault('basarisiz', {})

    if 'merkez' not in durum:
        iller = istek('GetCities')
        merkez = {}
        ilce = {}
        for il in iller:
            ilceler = istek(f"GetDistricts?cityId={il['Id']}")
            time.sleep(1)
            if ilceler:
                d = merkez_ilce(il, ilceler)
                merkez[str(il['Id'])] = {'il': il['Name'], **d}
                for x in ilceler:
                    if x['Id'] != d['Id']:
                        ilce[f"d{x['Id']}"] = {'il': f"{il['Name']} {x['Name']}", 'ilId': str(il['Id']), **x}
        durum['merkez'] = merkez
        if a.mod == 'ilce':
            durum['ilce'] = ilce
        kaydet(a, durum)
    merkez = durum['merkez']
    print(f'{len(merkez)} il merkezi.', flush=True)

    nokta = dict(merkez)
    ciftler = set()
    if a.mod == 'il':
        konum = {k: (d['Latitude'], d['Longitude']) for k, d in merkez.items()}
        for k in merkez:
            yakin = sorted((x for x in merkez if x != k), key=lambda x: hav(konum[k], konum[x]))[:a.k]
            for x in yakin:
                ciftler.add('-'.join(sorted((k, x), key=int)))
    else:
        # İl merkezinden her ilçeye: il içindeki yollar (ör. Diyarbakır–Bismil).
        nokta.update(durum['ilce'])
        for k, d in durum['ilce'].items():
            m = merkez[d['ilId']]
            if hav((m['Latitude'], m['Longitude']), (d['Latitude'], d['Longitude'])) >= a.min_km * 1000:
                ciftler.add(f"{d['ilId']}-{k}")
    oncelik = [tr_kucuk(x) for x in a.oncelik.split(',') if x.strip()]

    def sira(c):
        il = tr_kucuk(nokta[c.split('-')[0]]['il'])
        return (oncelik.index(il) if il in oncelik else len(oncelik), c)
    tamam = set(durum['tamam'])
    kalan = [c for c in sorted(ciftler, key=sira)
             if c not in tamam and durum['basarisiz'].get(c, 0) < a.en_fazla_deneme]
    print(f'{len(ciftler)} rota, {len(tamam)} tamam, {len(kalan)} kalan. '
          f'Şu an {len(durum["koridorlar"])} koridor.', flush=True)

    i = 0
    while i < len(kalan) and time.time() < bitis:
        c = kalan[i]
        k1, k2 = c.split('-')
        d1, d2 = nokta[k1], nokta[k2]
        ts = rota(d1, d2)
        if ts is None:
            durum['basarisiz'][c] = durum['basarisiz'].get(c, 0) + 1
            kaydet(a, durum)
            if time.time() + a.sinir_bekle > bitis:
                print('Sınıra takıldı, süre yetmiyor; durum kaydedildi.', flush=True)
                break
            print(f'Sınıra takıldı; {a.sinir_bekle / 60:.0f} dk bekleniyor.', flush=True)
            time.sleep(a.sinir_bekle)
            if durum['basarisiz'][c] >= a.en_fazla_deneme:
                print(f"  {d1['il']} – {d2['il']} atlandı.", flush=True)
                i += 1
            continue
        yeni = 0
        for t in ts:
            kid = f"icisleri-{t['id']}"
            if kid not in durum['koridorlar']:
                durum['koridorlar'][kid] = donustur(t)
                yeni += 1
        durum['tamam'].append(c)
        durum['basarisiz'].pop(c, None)
        kaydet(a, durum)
        print(f"[{len(durum['tamam'])}/{len(ciftler)}] {d1['il']} – {d2['il']}: {len(ts)} koridor, "
              f"{yeni} yeni (toplam {len(durum['koridorlar'])})", flush=True)
        i += 1
        time.sleep(a.bekle)

    kaydet(a, durum)
    kalan_n = len([c for c in ciftler if c not in set(durum['tamam'])])
    print(f"\nDurum: {len(durum['koridorlar'])} koridor, {len(durum['tamam'])}/{len(ciftler)} rota tamam, "
          f'{kalan_n} rota kaldı.')


if __name__ == '__main__':
    main()
