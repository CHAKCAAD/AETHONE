<div align="center">

<img src="design/brand/readme-banner.svg" width="100%" alt="AETHONE — köp protokolly tunnel we proksi müşderisi">

**Android üçin köp protokolly tunnel we proksi müşderisi**

<p align="center">
  <a href="https://t.me/AETHONE"><img src="design/brand/telegram.svg" width="96" height="28" align="middle" alt="AETHONE on Telegram"></a>&nbsp;&nbsp;
  <a href="https://github.com/CHAKCAAD/AETHONE/releases/latest"><img src="design/brand/releases.svg" width="96" height="28" align="middle" alt="Latest AETHONE releases"></a>&nbsp;&nbsp;
  <a href="LICENSE"><img src="design/brand/license.svg" width="96" height="28" align="middle" alt="GNU AGPL-3.0 license"></a>
</p>

[🇬🇧 English](README.md) · [🇮🇷 فارسی](README.fa.md) · [🇷🇺 Русский](README.ru.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇹🇲 Türkmençe](README.tk.md)

</div>

> **Terjime ýagdaýy:** Bu türkmençe tekst ýerli dil hünärmeni tarapyndan entek tassyklanmady. Tehniki ýa-da dil ýalňyşlyklaryny habar bermegiňizi haýyş edýäris.

---

## Taslama barada

AETHONE birnäçe tor tehnologiýalaryny we birikme hereketlendirijilerini bir interfeýsde birleşdirýär. Ol tunnel we proksi birikmelerini bir programmadan sazlamagy we dolandyrmagy aňsatlaşdyrýar.

Esasy platforma Android bolup durýar. Windows müşderisi hem elýeterlidir, ýöne häzirlikçe **synag** tapgyrynda.

## Mümkinçilikler

- **Köp protokolly birikme:** MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon we Lantern ýaly tehnologiýalaryň integrasiýasy, şeýle hem Lantern over WARP we WARP over Lantern ýaly birleşdirilen protokollar.
- **Gibrid marşrutlaşdyrma:** tor ugurlaryny birleşdirmek we ikinji ugurdan geçjek programmalary saýlamak; domen we IP düzgünleri hem goldanylýar. Android we Windows-da elýeterli.
- **Tunnel we proksi režimi:** Android VPN tuneli ýa-da ýerli SOCKS5 proksisi. Windows-da Tunel, Proksi ýa-da Ulgam proksisi režimini saýlap bilersiňiz.
- **Programmalar boýunça marşrutlaşdyrma:** saýlanan programmalary tuneliň içine goşmak ýa-da tunelden çykarmak.
- **Akylly Auto:** her toruň taryhyna esaslanyp birikme ugurlaryna baha bermek, Psiphon-y hem kandidatlaryň hataryna goşmak, zerur bolanda MASQUE-ni HTTP/2 bilen HTTP/3 arasynda geçirmek we gysga kesilmelerden soň birikmäni dikeltmek.
- **Telegram proksisi (Windows):** Telegram Desktop üçin VPN-den garaşsyz işleýän içki ýerli MTProto proksisi; «Telegram-da aç» düwmesi bilen bir basyşda sazlanýar.
- **Trafik analitikasy:** programmalar we torlar boýunça sarp ediş, gündelik diagramma we tendensiýa bilen. Android-da mundan başga-da mobil maglumat, Wi-Fi we rouming üçin her programma boýunça çäkleri bellemek bolýar.
- **SNI gurallary:** öz SNI bahalaryňy dolandyrmak we birikme skanlaryny işletmek. Psiphon-yň CDN režimi üçin bir basyşda işledilýän CDN gyra düwünleriniň skaneri hem bar.
- **Birikme jikme-jiklikleri:** birikenden soň işjeň birikmäniň giriş IP salgysy, porty we SNI-si görkezilýär.
- **Çalt dolandyryş:** baş ekran widjeti, Quick Settings plitkasy we birikmäni dolandyrýan bildiriş.
- **Köp dilli interfeýs:** pars, iňlis, rus, ýönekeýleşdirilen hytaý we türkmen dilleri.

Mümkinçilikleriň elýeterliligi platforma we wersiýa baglydyr. Iş ýüzündäki ýagdaýy we synag ýazgylaryny [mümkinçilikler matrisasynda](docs/FEATURE_MATRIX.md) görüň.

## v1.0.7 wersiýasynda näme täze

- **Windows üçin Telegram proksisi:** Telegram Desktop üçin VPN-den aýry işleýän ýerli MTProto proksisi. VPN Ulgam proksisi ýa-da TUN režiminde birikdirilende hem işlemegini dowam etdirýär, Telegram serwerlerine göni baryp bolmasa Cloudflare arkaly ätiýaçlyk ugurlaryna geçýär we atlary öz DNS we DNS over HTTPS çözüjisi arkaly kesgitleýär. Deslapky ýagdaýda 1443 portuny ulanýar (porty üýtgedip bolýar), Windows açylanda AETHONE bilen bilelikde işe girip bilýär, onuň trafik sarp edişi bolsa Maglumat dolandyryşynda görkezilýär.
- **Windows-da marşrutlaşdyrma:** akymlar derejesinde işleýän täze marşrutlaşdyrma hereketlendirijisi Windows-a gibrid ugurlary we programmalar boýunça tunellemäni getirýär; şeýle hem täze Ulgam proksisi režimi goşuldy.
- **Windows-da trafik analitikasy:** programmalar we torlar boýunça sarp ediş, gündelik diagramma we sarp ediş tendensiýasy.
- **Lantern over WARP we WARP over Lantern:** Android we Windows üçin iki sany täze birleşdirilen protokol.
- **Has akylly Auto režimi:** ugurlara baha bermek we dikeltmek, Psiphon Auto kandidatlarynyň hatarynda, HTTP/2 ⇄ HTTP/3 geçişi deslapky ýagdaýda açyk. MASQUE indi deslapky ýagdaýda HTTP/2 ulanýar; özüňiz saýlan transport saklanýar.
- **Psiphon CDN gyra skaneri:** Psiphon-yň CDN režimi üçin işleýän CDN gyra düwünlerini tapýar.
- **Aether Pro sazlamalary:** Aether 2.5.0 çekirdeginiň ähli opsiýalaryny jemleýän giňişleýin sazlamalar merkezi, şeýle hem Tor we Psiphon üçin çekirdek opsiýalary.
- **Baş ekranyň täze «Psiphon» görnüşi:** doly ekranly karta we süýşürip birikmek; öňki görnüşler hem elýeterli.
- **Birikme jikme-jiklikleri:** birikenden soň giriş IP salgysy, porty we SNI.
- **Şahsylaşdyrma:** aksent reňkini saýlamak we sazlamalar kategoriýalarynyň aksent reňkindäki nyşanlary.
- **Habarlar we loglar:** programmanyň içindäki habarlar indi ekranyň ýokarsynda görkezilýär; çekirdek loglaryny ýazmak islege bagly (deslapky ýagdaýda öçük) we olardaky duýgur maglumatlar gizlenýär.
- **Android goragy:** gorag saklamasy (protection hold), hemişe açyk VPN (Always-on) bilen işleýiş we VPN ulgam ýa-da başga programma tarapyndan alnanda görkezilýän bildiriş gowulandyryldy.
- **Aýryldy:** TLS fragment opsiýasy.

## Protokollar we marşrutlaşdyrma

| Ugur | Görnüşler |
|---|---|
| Protokol toparlary | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM |
| Goşmaça birikme hereketlendirijileri | Tor, Psiphon, Lantern |
| Birleşdirilen protokollar | Psiphon, Tor ýa-da Lantern over WARP, şeýle hem WARP over Psiphon, Tor ýa-da Lantern |
| Birikme režimleri | Android: VPN tuneli we ýerli SOCKS5 proksisi. Windows: Tunel (TUN), Proksi we Ulgam proksisi |
| Programma marşrutlaşdyrmasy | Programmalary tuneliň içine goşmak ýa-da tunelden çykarmak |
| Gibrid marşrutlaşdyrma | Esasy we ikinji ugurlar, domen we IP/CIDR düzgünleri |
| Telegram proksisi (Windows) | Telegram Desktop üçin VPN-den garaşsyz ýerli MTProto proksisi |

Bu sanaw ähli kombinasiýalaryň her platformada elýeterlidigini ýa-da hemmesiniň iş wagtyndaky synaglardan geçendigini aňlatmaýar. Takyk ýagdaý üçin [mümkinçilikler matrisasyna](docs/FEATURE_MATRIX.md) serediň.

## Platformalaryň ýagdaýy

| Platforma | Ýagdaýy | Bellikler |
|---|---|---|
| Android 7+ | **Esasy platforma** | Durnukly wersiýalar GitHub Releases arkaly çap edilýär. |
| Windows 10 (1809+) / 11 | **Synag tapgyry** | x64 we ARM64 gurnaýjylary bar; olarda gibrid marşrutlaşdyrma, Ulgam proksisi režimi, trafik analitikasy we Telegram proksisi bar. Käbir mümkinçilikler doly bolman ýa-da durnuksyz işläp biler. |
| Beýleki desktop platformalar | Işlenip düzülýär | Android bilen deň mümkinçilikleri bar diýip hasap etmäň. |

## Ýüklemek

Iň soňky çykarylan wersiýalary **[GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest)** sahypasyndan alyň.

- **Android:** enjamyňyzyň arhitekturasyna laýyk APK saýlaň. Häzirki zaman telefonlaryň köpüsi üçin arm64-v8a laýyk gelýär. v1.0.7 wersiýasynda arm64-v8a, armeabi-v7a we x86_64 üçin APK faýllary bar; bu wersiýada uniwersal APK ýok.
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
| [Traffic Analytics](docs/traffic-analytics.md) | Trafik analitikasynyň dizaýny we işleýşi. |
| [Windows Telegram Proxy](docs/windows-telegram-proxy.md) | Windows-da Telegram proksisiniň dizaýny, marşrutlaşdyrmasy, DNS-i we Kill Switch bilen işleýşi. |
| [Lantern ⇄ WARP hybrids](docs/lantern-hybrid.md) | Lantern over WARP we WARP over Lantern. |
| [Psiphon CDN scanner](docs/psiphon-cdn-scanner.md) | Psiphon-yň CDN režimi üçin gyra skaneri. |
| [Aether Pro settings](docs/aether-pro-settings.md) | Pro sazlamalar merkezindäki ähli Aether çekirdek opsiýalary. |
| [Connection details](docs/connection-details.md) | Birikenden soň giriş IP salgysy, porty we SNI. |
| [Core logs](docs/core-logs.md) | Çekirdek loglaryny islege görä ýazmak, göwrüm çäkleri we duýgur maglumatlary gizlemek. |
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
| [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) | Python | Windows Telegram proksisiniň esasy bölegi (ýerli MTProto proksisi). |

Aether programma prosesiniň içinde işleýär, Zeptun JNI arkaly çagyrylýar, Lantern bolsa aýratyn proses hökmünde işe girýär. Lantern integrasiýasynyň bir bölegi [MSN-GUARD](https://github.com/mbm110/MSN-GUARD) taslamasyndan uýgunlaşdyryldy. Windows-da Telegram proksisi aýratyn proses hökmünde işleýär: ol berkidilen wersiýadaky tg-ws-proxy esasy böleginiň daşyndaky AETHONE başlatgyjysy bolup, PyInstaller bilen gaplanýar.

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

Taslama Android VPN dolandyryşyny we Kill Switch integrasiýasyny öz içine alýar. Windows üçin WFP esasly Kill Switch işlenip düzülýär we entek ulanyjylar üçin açylmady, şonuň üçin Windows-da Kill Switch-e bil baglamaň. Hakyky howpsuzlyk häsiýeti operasiýa ulgamynyň sazlamalaryna, marşrutlaşdyrma režimine we işleýän komponentlere baglydyr. Resminamalar mümkinçilikleriň koddaky ýerine ýetirilişini we olaryň synagdan geçiş ýagdaýyny aýratyn görkezýär; kodda bolmagy her enjamda dogry işleýändigini subut etmeýär.

Ähli marşrutlaşdyrma konfigurasiýalary üçin hakyky enjamda trafik syzmasy synaglary doly tamamlanmady. Ýokary töwekgelçilikli şertlerde ulanmazdan öň [mümkinçilikler matrisasyny](docs/FEATURE_MATRIX.md), çykaryş belliklerini we howpsuzlyk resminamalaryny okaň.

Buglary we teklipleri [GitHub Issues](https://github.com/CHAKCAAD/AETHONE/issues) arkaly iberiň ýa-da [Telegram kanalyna](https://t.me/AETHONE) ýazyň.

## Minnetdarlyk

AETHONE-yň esaslanýan Aether, Zeptun, Lantern, Psiphon, Lyrebird we beýleki açyk çeşmeli taslamalaryň awtorlaryna hem-de goldaýjylaryna minnetdarlyk bildirýäris.

Windows Telegram proksisi Flowseal-yň [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) taslamasyna esaslanýar. Ol MIT ygtyýarnamasy boýunça ulanylýar we v1.12.0 wersiýasynda (commit `3fc8b9ee984fc36f52d59b2323735dc8d681864d`) berkidildi. Flowseal-a we tg-ws-proxy taslamasyna goşant goşanlaryň hemmesine çyn ýürekden minnetdarlyk bildirýäris: bu mümkinçilik olaryň zähmeti bilen döredi. Proksi [PyInstaller](https://pyinstaller.org/) bilen gaplanýar. PyInstaller GPL-2.0-or-later ygtyýarnamasy boýunça ýaýradylýar; onuň bootloader bölegi üçin aýratyn kadadan çykma bar, ol bu bölegi gaplanan programma goşmaga we şol ygtyýarnamanyň çäklendirmelerisiz onuň bilen bilelikde ýaýratmaga rugsat berýär. Jikme-jiklikler: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Ygtyýarnama

AETHONE **GNU Affero General Public License v3.0 (AGPL-3.0)** boýunça ýaýradylýar. Üçünji tarap komponentleri öz ygtyýarnamalaryna eýerýär. Jikme-jiklikler [LICENSE](LICENSE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) we [licenses](licenses/) bukjasynda.
