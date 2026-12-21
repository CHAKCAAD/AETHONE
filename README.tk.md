<div align="center">

<img src="design/brand/readme-banner.svg" width="100%" alt="AETHONE — köp protokolly tunnel we proksi müşderisi">

**Android üçin köp protokolly tunnel we proksi müşderisi**

<p align="center">
  <a href="https://t.me/AETHONE"><img src="design/brand/telegram.svg" width="130" height="37" align="middle" alt="AETHONE on Telegram"></a>&ensp;&ensp;
  <a href="https://github.com/CHAKCAAD/AETHONE/releases/latest"><img src="design/brand/releases.svg" width="130" height="37" align="middle" alt="Latest AETHONE releases"></a>&ensp;&ensp;
  <a href="LICENSE"><img src="design/brand/license.svg" width="130" height="37" align="middle" alt="GNU AGPL-3.0 license"></a>
</p>

[🇬🇧 English](README.md) · [🇮🇷 فارسی](README.fa.md) · [🇷🇺 Русский](README.ru.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇹🇲 Türkmençe](README.tk.md)

</div>

> **Terjime ýagdaýy:** Bu türkmençe tekst ýerli dil hünärmeni tarapyndan entek tassyklanmady. Tehniki ýa-da dil ýalňyşlyklaryny habar bermegiňizi haýyş edýäris.

---

## Taslama barada

AETHONE birnäçe tor tehnologiýalaryny we birikme hereketlendirijilerini bir interfeýsde birleşdirýär. Ol tunnel we proksi birikmelerini bir programmadan sazlamagy we dolandyrmagy aňsatlaşdyrýar.

Esasy platforma Android bolup durýar. Windows müşderisi hem elýeterlidir, ýöne häzirlikçe **synag** tapgyrynda.

## Mümkinçilikler

- **Köp protokolly birikme:** MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon we Lantern ýaly tehnologiýalaryň integrasiýasy.
- **Gibrid marşrutlaşdyrma:** tor ugurlaryny birleşdirmek we ikinji ugurdan geçjek programmalary saýlamak; domen we IP düzgünleri hem goldanylýar.
- **Tunnel we proksi režimi:** Android VPN tuneli ýa-da ýerli SOCKS5 proksisi.
- **Programmalar boýunça marşrutlaşdyrma:** saýlanan programmalary tuneliň içine goşmak ýa-da tunelden çykarmak.
- **Akylly Auto:** her toruň taryhyny göz öňünde tutup birikme wariantlaryny saýlamak we gysga kesilmelerden soň birikmäni dikeltmek.
- **Trafik dolandyryşy:** mobil maglumat, Wi-Fi we rouming üçin her programma boýunça çäkler.
- **SNI gurallary:** öz SNI bahalaryňy dolandyrmak we birikme skanlaryny işletmek.
- **Çalt dolandyryş:** baş ekran widjeti, Quick Settings plitkasy we birikmäni dolandyrýan bildiriş.
- **Köp dilli interfeýs:** pars, iňlis, rus, ýönekeýleşdirilen hytaý we türkmen dilleri.

Mümkinçilikleriň elýeterliligi platforma we wersiýa baglydyr. Iş ýüzündäki ýagdaýy we synag ýazgylaryny [mümkinçilikler matrisasynda](docs/FEATURE_MATRIX.md) görüň.

## Protokollar we marşrutlaşdyrma

| Ugur | Görnüşler |
|---|---|
| Protokol toparlary | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM |
| Goşmaça birikme hereketlendirijileri | Tor, Psiphon, Lantern |
| Birikme režimleri | Android VPN tuneli we ýerli SOCKS5 proksisi |
| Programma marşrutlaşdyrmasy | Programmalary tuneliň içine goşmak ýa-da tunelden çykarmak |
| Gibrid marşrutlaşdyrma | Esasy we ikinji ugurlar, domen we IP/CIDR düzgünleri |

Bu sanaw ähli kombinasiýalaryň her platformada elýeterlidigini ýa-da hemmesiniň iş wagtyndaky synaglardan geçendigini aňlatmaýar. Takyk ýagdaý üçin [mümkinçilikler matrisasyna](docs/FEATURE_MATRIX.md) serediň.

## Platformalaryň ýagdaýy

| Platforma | Ýagdaýy | Bellikler |
|---|---|---|
| Android 7+ | **Esasy platforma** | Durnukly wersiýalar GitHub Releases arkaly çap edilýär. |
| Windows 10 (1809+) / 11 | **Synag tapgyry** | x64 we ARM64 gurnaýjylary bar; käbir mümkinçilikler doly bolman ýa-da durnuksyz işläp biler. |
| Beýleki desktop platformalar | Işlenip düzülýär | Android bilen deň mümkinçilikleri bar diýip hasap etmäň. |

## Ýüklemek

Iň soňky çykarylan wersiýalary **[GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest)** sahypasyndan alyň.

- **Android:** enjamyňyzyň arhitekturasyna laýyk APK saýlaň. Häzirki zaman telefonlaryň köpüsi üçin arm64-v8a laýyk gelýär.
- **Windows:** Intel/AMD kompýuterleriň köpüsi üçin x64, Windows on ARM enjamlary üçin ARM64 saýlaň. Windows wersiýasy henizem synag tapgyrynda.

Faýllary diňe resmi repodan ýükläň. Gurmazdan öň çykaryş belliklerini okaň we çap edilen barlag jemlerini barlaň.

## Başlamak

1. Enjamyňyza laýyk wersiýany [GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest) sahypasyndan ýükläň.
2. AETHONE programmasyny guruň we açyň.
3. Birikme režimini we protokoly saýlaň.
4. Marşrutlaşdyrma sazlamalaryny barlap, birigiň.

## Resminamalar

| Resminama | Düşündiriş |
|---|---|
| [Feature Matrix](docs/FEATURE_MATRIX.md) | Mümkinçilikler, ýerine ýetiriliş ýagdaýy we synag bellikleri. |
| [Local Build Guide — English](docs/LOCAL_BUILD.md) | Android programmasyny we native komponentlerini ýerli gurmak. |
| [Hybrid Routing](docs/hybrid-routing.md) | Gibrid marşrutlaşdyrmanyň dizaýny we işleýşi. |
| [Smart Auto Specification](docs/SMART_AUTO_SPEC.md) | Birikmäni saýlamak we dikeltmek logikasy. |
| [Data Manager](docs/data-manager.md) | Programmalar boýunça trafik çäkleri. |
| [SNI Manager](docs/sni-manager.md) | SNI sazlamalary we skaneri. |
| [Updater](docs/updater.md) | Android içki täzelenmesiniň dizaýny we barlagy. |

## Arhitektura we garaşlylyklar

AETHONE interfeýsi Flutter bilen döredildi we birnäçe native komponent bilen işleýär.

| Komponent | Dil | Wezipesi |
|---|---|---|
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | Esasy birikme hereketlendirijisi we protokol integrasiýalary. |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | Userspace TUN hereketlendirijisi we Android VPN bilen ýerli proksiniň arasyndaky köpri. |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern birikme hereketlendirijisi. |
| [Psiphon Tunnel Core](https://github.com/Psiphon-Labs/psiphon-tunnel-core) | Go | Psiphon tor komponenti. |
| [Lyrebird](https://gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird) | Go | Tor integrasiýasy üçin plagin transportlary. |

Aether programma prosesiniň içinde işleýär, Zeptun JNI arkaly çagyrylýar, Lantern bolsa aýratyn proses hökmünde işe girýär. Lantern integrasiýasynyň bir bölegi [MSN-GUARD](https://github.com/mbm110/MSN-GUARD) taslamasyndan uýgunlaşdyryldy.

Komponentleriň wersiýalary we reviziýalary repodaky build konfigurasiýasy arkaly dolandyrylýar. Ygtyýarnamalar barada maglumat [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) faýlynda we [licenses](licenses/) bukjasynda bar.

## Çeşme kodundan ýygnamak

Android üçin doly APK ýygnamakda Flutter bilen birlikde Rust, Go we Zig native komponentleri hem gerek.

~~~bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze
flutter test
~~~

APK-ni taýýarlamazdan öň degişli ABI üçin native komponentleri scripts/build_native.sh we scripts/build_lantern.sh arkaly ýygnaň.

Ýygnamak boýunça iňlisçe gollanma: [docs/LOCAL_BUILD.md](docs/LOCAL_BUILD.md).

## Howpsuzlyk we taslamanyň ýagdaýy

AETHONE işjeň ösdürilýär. Esasy platforma Android bolup, Windows müşderisi synag tapgyrynda galýar.

Taslama Android VPN dolandyryşyny we Kill Switch integrasiýasyny öz içine alýar. Hakyky howpsuzlyk häsiýeti operasiýa ulgamynyň sazlamalaryna, marşrutlaşdyrma režimine we işleýän komponentlere baglydyr. Resminamalar mümkinçilikleriň koddaky ýerine ýetirilişini we olaryň synagdan geçiş ýagdaýyny aýratyn görkezýär; kodda bolmagy her enjamda dogry işleýändigini subut etmeýär.

Ähli marşrutlaşdyrma konfigurasiýalary üçin hakyky enjamda trafik syzmasy synaglary doly tamamlanmady. Ýokary töwekgelçilikli şertlerde ulanmazdan öň [mümkinçilikler matrisasyny](docs/FEATURE_MATRIX.md), çykaryş belliklerini we howpsuzlyk resminamalaryny okaň.

Buglary we teklipleri [GitHub Issues](https://github.com/CHAKCAAD/AETHONE/issues) arkaly iberiň ýa-da [Telegram kanalyna](https://t.me/AETHONE) ýazyň.

## Minnetdarlyk

AETHONE-yň esaslanýan Aether, Zeptun, Lantern, Psiphon, Lyrebird we beýleki açyk çeşmeli taslamalaryň awtorlaryna hem-de goldaýjylaryna minnetdarlyk bildirýäris.

## Ygtyýarnama

AETHONE **GNU Affero General Public License v3.0 (AGPL-3.0)** boýunça ýaýradylýar. Üçünji tarap komponentleri öz ygtyýarnamalaryna eýerýär. Jikme-jiklikler [LICENSE](LICENSE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) we [licenses](licenses/) bukjasynda.
