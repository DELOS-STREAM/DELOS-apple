import Foundation

/// The phone's page (`PhoneKeyPage` of DELOS for Android, PhoneKeyPage.kt): self-contained, in the app's language, with the
/// palette's colors and the two fonts inlined. The submitted key and the capability URL are never rendered into it.
struct PhoneKeyPage: Sendable {
    private let hues: String
    private let background: String
    private let accent: String
    private let onAccent: String
    private let fonts: String
    private let direction: String
    private let language: String
    private let title = L("phone_key_page_title").htmlEscaped
    private let saved = L("phone_key_page_saved").htmlEscaped
    private let done = L("phone_key_saved").htmlEscaped
    private let label = L("phone_key_field").htmlEscaped
    private let send = L("phone_key_send").htmlEscaped
    private let sending = L("phone_key_sending").htmlEscaped
    private let rejected = L("phone_key_rejected").htmlEscaped
    private let privacy = L("phone_key_privacy").htmlEscaped
    private let destination: String
    private let getKey = L("phone_key_get").htmlEscaped
    private let closed = L("phone_key_closed").htmlEscaped
    private let retry = L("phone_key_reopen").htmlEscaped

    /// [device]: this device's name on the page ("Sending to …"); the colors are the palette's (Android passes a dark
    /// background as is and #0b0f17 for a light palette).
    init(device: String, colors: DelosColors, fonts: String = PhoneKeyPage.fonts) {
        hues = "\(Self.number(colors.baseHue)),\(Self.number(colors.accentHue)),\(Self.number(colors.accent2Hue))"
        background = colors.dark ? colors.bg.css : "#0b0f17"
        accent = colors.accent.css
        onAccent = colors.onAccent.css
        self.fonts = fonts
        let locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")
        language = locale.identifier(.bcp47)
        direction = Locale.Language(identifier: locale.identifier).characterDirection == .rightToLeft ? "rtl" : "ltr"
        destination = L("phone_key_page_note", device).htmlEscaped
    }

    /// A hue as Kotlin prints a Float ("212.0").
    private static func number(_ value: Double) -> String { String(Float(value)) }

    func render(_ page: PhoneKeyReceiver.Page) -> String {
        let isSaved = page == .saved
        let entry = isSaved ? "" : """
            <section id="entry"><span class="device">\(destination)</span><h1>\(title)</h1>
            <form method="post" autocomplete="off" class="card"><label for="key">\(label)</label>
            <input type="password" name="key" id="key" placeholder="\(label)" required maxlength="256" spellcheck="false" autocapitalize="off" dir="ltr">
            <p id="rejected" role="alert" class="warn" \(page == .rejected ? "" : "hidden")>\(rejected)</p>
            <button type="submit" data-send="\(send)" data-sending="\(sending)"><span class="sweep" aria-hidden="true"><i></i></span><svg aria-hidden="true" viewBox="0 0 256 256" width="22" height="22" fill="currentColor"><path d="M216.57,39.43A80,80,0,0,0,83.91,120.78L28.69,176A15.86,15.86,0,0,0,24,187.31V216a16,16,0,0,0,16,16H72a8,8,0,0,0,8-8V208H96a8,8,0,0,0,8-8V184h16a8,8,0,0,0,5.66-2.34l9.56-9.57A79.73,79.73,0,0,0,160,176h.1A80,80,0,0,0,216.57,39.43ZM180,92a16,16,0,1,1,16-16A16,16,0,0,1,180,92Z"/></svg><span>\(send)</span></button>
            <p class="get">\(getKey) <a href="https://www.steamgriddb.com/profile/preferences/api" rel="noreferrer">steamgriddb.com/profile/preferences/api</a></p>
            </form></section><footer>\(privacy)</footer>
            """
        return """
            <!doctype html><html lang="\(language)" dir="\(direction)"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1"><title>\(title)</title>
            <style>
            \(fonts)
            :root{--bg:\(background);--accent:\(accent);--on-accent:\(onAccent);--surface:#171e2b;--surface2:#202a3a}
            *{box-sizing:border-box}[hidden]{display:none!important}html{color-scheme:dark}body{margin:0;background:var(--bg);color:#f5f3ed;font:16px/1.45 Figtree,system-ui,sans-serif}
            canvas{position:fixed;inset:0;width:100%;height:100%;pointer-events:none}
            main{position:relative;margin:auto;min-height:100vh;min-height:100dvh;max-width:440px;padding:60px 28px 28px;display:flex;flex-direction:column;gap:28px}
            header{display:flex;align-items:center;gap:12px;font:600 18px Unbounded,system-ui;letter-spacing:.14em}header i{display:inline-block;width:26px;height:26px;border:3px solid #fbbd44;border-radius:50%;position:relative}header i:after{content:'';position:absolute;right:-5px;top:-3px;width:8px;height:8px;border-radius:50%;background:#4fd2ee}
            #entry{display:grid;gap:28px}.device{justify-self:start;display:flex;align-items:center;gap:8px;border:1px solid #526075;border-radius:18px;padding:8px 14px;background:#1a2535b3;color:#d0d5df;font-size:14px;font-weight:600;overflow-wrap:anywhere}.device:before{content:'';width:8px;height:8px;flex:none;border-radius:50%;background:#9febbd}
            h1{font:600 30px/1.2 Unbounded,system-ui;letter-spacing:-.02em;margin:0}p{color:#d0d5df;margin:0}a{color:#81dff1;overflow-wrap:anywhere}
            .card{padding:28px 24px;display:grid;gap:20px;border:1px solid #526075;border-radius:28px;background:#171e2be0;background:color-mix(in srgb,var(--surface) 45%,transparent);backdrop-filter:blur(5px) saturate(1.1);-webkit-backdrop-filter:blur(5px) saturate(1.1)}
            label{font-size:14px;color:#b4becf;font-weight:600;text-transform:uppercase;letter-spacing:.06em}input{width:100%;padding:16px 18px;min-height:56px;border-radius:18px;border:1px solid #526075;background:#202a3a;background:color-mix(in srgb,var(--surface2) 70%,transparent);color:inherit;font:inherit}
            input:focus-visible,button:focus-visible,a:focus-visible{outline:2px solid #fbbd44;outline-offset:3px}
            button{position:relative;min-height:50px;border:0;border-radius:25px;background:var(--accent);color:var(--on-accent);font:700 16px Figtree,system-ui;cursor:pointer;display:flex;align-items:center;justify-content:center;gap:10px;isolation:isolate;box-shadow:0 0 26px 3px #f6b73c44,0 0 56px 4px #f6b73c1c;transition:transform 130ms}
            button:not(:disabled):active{transform:scale(.96)}
            .sweep{position:absolute;inset:-7px;border-radius:32px;padding:3px;z-index:-1;overflow:hidden;pointer-events:none;-webkit-mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);-webkit-mask-composite:xor;mask-composite:exclude}
            /* The band turns by transform, not an animated custom property: phone browsers without @property kept it still */
            .sweep i{position:absolute;left:50%;top:50%;width:640px;height:640px;margin:-320px 0 0 -320px;background:conic-gradient(transparent 0 62%,#f6b73c55 74%,#ffe2a0 82%,#f6b73c55 90%,transparent 100%);animation:sweep 5800ms linear infinite}
            @keyframes sweep{to{transform:rotate(360deg)}}
            form:has(input:placeholder-shown) button,button:disabled{opacity:.45;box-shadow:none}
            form:has(input:placeholder-shown) .sweep,button:disabled .sweep{display:none}
            .get{font-size:14px}footer{margin-top:auto;color:#b4becf;font-size:13px}main:has(.result:not([hidden])) footer{display:none}.warn{color:#ffd08a}.result{margin:auto 0;padding:40px 22px;justify-items:center;text-align:center}.result b{font-size:64px;line-height:1;color:#9febbd}.result.warn b{color:#ffd08a}
            header,.device,h1,.card,footer{animation:rise 560ms cubic-bezier(.25,.1,.25,1) both}
            .device,.result{animation-delay:46ms}#entry h1{animation-delay:92ms}form.card{animation-delay:138ms}footer{animation-delay:184ms}
            @keyframes rise{from{opacity:0;transform:translateY(18px)}}
            .result h1{animation:none}.result b{animation:pop 700ms cubic-bezier(.34,1.56,.64,1) 120ms both}
            @keyframes pop{from{opacity:0;transform:scale(.86)}}
            @media(prefers-reduced-motion:reduce){canvas,header,.device,h1,.card,footer,.result b{animation:none}button{transition:none}.sweep{display:none}}
            </style></head><body><canvas id="contour" data-hues="\(hues)" aria-hidden="true"></canvas><main><header><i aria-hidden="true"></i>DELOS</header>\(entry)
            <section class="card result" id="saved" tabindex="-1" \(isSaved ? "" : "hidden")><b aria-hidden="true">✓</b><h1>\(saved)</h1><p>\(done)</p></section>
            <section class="card result warn" id="closed" tabindex="-1" hidden><b aria-hidden="true">⚠</b><h1>\(closed)</h1><p>\(retry)</p></section>
            </main><script>\(PhoneKeyScript.source)</script></body></html>
            """
    }

    /// The fonts of the page, inlined so it makes no other request: woff2 subsets (Latin, Latin Extended, Cyrillic;
    /// Unbounded fixed at its SemiBold weight), about 90 KB instead of the app's TTFs, so the page loads quickly over a slow
    /// Wi-Fi link. Other scripts fall back to the phone's own fonts (`phoneFont` of PhoneKeyScreen.kt).
    static let fonts = font("unbounded", "Unbounded", "600") + font("figtree", "Figtree", "100 900")

    private static func font(_ file: String, _ name: String, _ weight: String) -> String {
        guard let url = Bundle.module.url(forResource: file, withExtension: "woff2"), let data = try? Data(contentsOf: url) else { return "" }
        return "@font-face{font-family:\(name);src:url(data:font/woff2;base64,\(data.base64EncodedString())) format('woff2');font-weight:\(weight);font-display:swap}"
    }
}

extension String {
    /// Android's `TextUtils.htmlEncode`: < > & ' " as entities.
    var htmlEscaped: String {
        var out = ""
        out.reserveCapacity(utf8.count)
        for character in self {
            switch character {
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "&": out += "&amp;"
            case "'": out += "&#39;"
            case "\"": out += "&quot;"
            default: out.append(character)
            }
        }
        return out
    }
}

extension RGBA {
    /// "#rrggbb" (`phoneCss` of PhoneKeyScreen.kt).
    var css: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
    }
}
