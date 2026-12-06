"""Türkiye'deki tüm ortalama hız koridorlarını icisleri.gov.tr'den toplar.

Sitede "tüm koridorlar" listesi yok; sorgu ekranı iki ilçe arasındaki rotadaki
koridorları döndürüyor. Bu betik her il merkezini en yakın K il merkeziyle
eşleştirip rotaları sorgular, koridorları kimliğe göre tekilleştirir ve
`ankara-izmir.json` ile aynı biçimde bir JSON üretir.

Kullanım:
  python3 topla.py --cikti turkiye.json --ham ham.json [--k 8] [--bekle 1.5]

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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cikti', required=True, help='Üretilecek koridor JSON dosyası')
    ap.add_argument('--ham', required=True, help='Ham SpeedTunnel kayıtlarının yazılacağı dosya')
    ap.add_argument('--k', type=int, default=8, help='Her il için sorgulanacak en yakın il sayısı')
    ap.add_argument('--bekle', type=float, default=4, help='İstekler arası bekleme (sn)')
    ap.add_argument('--en-fazla', type=int, default=0, help='Deneme için en fazla rota sayısı (0 = hepsi)')
    a = ap.parse_args()

    iller = istek('GetCities')
    print(f'{len(iller)} il alındı.', flush=True)
    merkez = {}
    for il in iller:
        ilceler = istek(f"GetDistricts?cityId={il['Id']}")
        time.sleep(a.bekle / 3)
        if ilceler:
            merkez[il['Id']] = (il, merkez_ilce(il, ilceler))
    print(f'{len(merkez)} il merkezi belirlendi.', flush=True)

    konum = {k: (d['Latitude'], d['Longitude']) for k, (_, d) in merkez.items()}
    ciftler = set()
    for k in merkez:
        yakin = sorted((x for x in merkez if x != k), key=lambda x: hav(konum[k], konum[x]))[:a.k]
        for x in yakin:
            ciftler.add(tuple(sorted((k, x))))
    ciftler = sorted(ciftler)
    if a.en_fazla:
        ciftler = ciftler[:a.en_fazla]
    print(f'{len(ciftler)} rota sorgulanacak (K={a.k}).', flush=True)

    tuneller, hatali = {}, []
    for n, (k1, k2) in enumerate(ciftler, 1):
        (i1, d1), (i2, d2) = merkez[k1], merkez[k2]
        form = {
            'fromLatitude': d1['Latitude'], 'fromLongitude': d1['Longitude'],
            'toLatitude': d2['Latitude'], 'toLongitude': d2['Longitude'],
            'fromDistrictId': d1['Id'], 'toDistrictId': d2['Id'],
        }
        ts = None
        # Site art arda çok istekte rotayı boş/başarısız döndürüyor (hız sınırı).
        # Rota çizgisi (Coordinates) gelmediyse cevap geçersiz sayılır, beklenip tekrar denenir.
        for deneme in range(6):
            try:
                r = istek('CreateRoute', form) or {}
                data = r.get('data') or {}
                if r.get('success') is not False and data.get('Coordinates'):
                    ts = data.get('SpeedTunnels') or []
                    break
                ozet = json.dumps(r, ensure_ascii=False)[:300]
            except Exception as e:
                ozet = str(e)[:300]
            bekle = min(60 * 2 ** deneme, 900)
            print(f'  ! geçersiz cevap ({ozet}) — {bekle} sn bekleniyor', flush=True)
            time.sleep(bekle)
        if ts is None:
            hatali.append(f"{i1['Name']}–{i2['Name']}")
            ts = []
        yeni = 0
        for t in ts:
            if t['id'] not in tuneller:
                tuneller[t['id']] = t
                yeni += 1
        print(f"[{n}/{len(ciftler)}] {i1['Name']} – {i2['Name']}: {len(ts)} koridor, {yeni} yeni"
              f" (toplam {len(tuneller)})", flush=True)
        time.sleep(a.bekle)

    with open(a.ham, 'w', encoding='utf-8') as f:
        json.dump(list(tuneller.values()), f, ensure_ascii=False)
    out = sorted((donustur(t) for t in tuneller.values()), key=lambda o: o['name'])
    with open(a.cikti, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))

    aktif = sum(1 for o in out if o['activity'] == 3)
    print(f'\nBitti: {len(out)} koridor ({aktif} aktif), {len(hatali)} hatalı rota.')
    for h in hatali:
        print('  hata:', h)
    if not out:
        sys.exit('Hiç koridor alınamadı.')


if __name__ == '__main__':
    main()
