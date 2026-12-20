# Glass IPTV
مشغّل IPTV بسيط للأندرويد والآيفون: رابط قناة أو قائمة M3U، قوائم متعددة ومفضلة، نافذة مصغّرة PiP، تشغيل صوت بالخلفية والشاشة مقفلة، وتصميم زجاجي على طراز Apple.

- **Android** (`app/`): Kotlin/Compose + Media3.
- **iPhone** (`ios/`): SwiftUI + AVPlayer، بنفس التصميم. الـIPA غير موقّع ويثبّت بـ SideStore/AltStore.

كل بناء ينشر Release واحدًا فيه الـAPK والـIPA معًا (`GlassIPTV-b<رقم>.apk` و`GlassIPTV-b<رقم>.ipa`).

مصدر SideStore للتحديثات على الآيفون:
`https://github.com/richomeless/GlassIPTV/releases/latest/download/altstore.json`
