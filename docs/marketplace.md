# KeyCrate marketplace: plan

**Built so far:**
- Extensions run sandboxed. They are native executables that talk JSON lines and run only while the deck is open.
- In the app: Browse with search, install, update and remove, plus checksum verification.
- The registry format, produced by `./build.sh registry`.

**Not built yet:**
- A hosted registry.
- The CI checks for submissions.
- Signature checks in the client.
- Paid extensions.

## How it fits together

```
developer ── builds, signs with their own Developer ID, notarizes ── uploads the zip (e.g. a GitHub release)
    └── pull request: manifest, download URL, SHA-256, Team ID ──▶ registry repo
                                                                       │ CI: download · signature, Team ID, notarization,
                                                                       │     entitlements · protocol smoke test
                                                                       ▼
                                                        static host: index.json
                                                                       │
KeyCrate ── Settings ▸ Extensions ▸ Browse ── search ── install ───────┘
         └─ verify SHA-256 + Team ID, quarantine on purpose ─▶ ~/.config/keycrate/extensions/<id>
```

The registry is one static file, `index.json`. It needs no server and costs nothing to host: GitHub Pages, Cloudflare R2 or Vercel Blob all work. The `registry` key in config.json points KeyCrate at it.

## Publishing (free extensions)

- **Developers sign and notarize their own extensions.** Alfred requires the same.
  - KeyCrate can't sign them. Section 5.1 of the [Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) says you "will not use Your Apple Certificates to sign any third party's application, … extension".
  - Under §5.4 Apple can revoke the certificate, so one bad extension could take KeyCrate's own signature down with it.
  - This replaces the earlier plan, in which KeyCrate's CI signed submissions with KeyCrate's Developer ID.
- **Cost for developers:** an Apple Developer account at $99 a year. Hobby extensions can still be installed by hand: Settings ▸ Extensions ▸ Open Folder.
- **Signed bundles, not bare executables.** A notarization ticket can't be stapled to a standalone binary. Without a stapled ticket, Gatekeeper can still check online.
  - Required: Developer ID signature, hardened runtime, secure timestamp, no `get-task-allow` ([Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)).
  - Apple asks for no more than 75 notarizations per day per account.
- **Submit = pull request** to a public registry repo. Each entry holds the manifest, download URL, SHA-256 and the developer's Team ID.
  - Automated review: CI downloads the zip, checks the hash, verifies the signature against the Team ID and the notarization, checks entitlements against an allowlist, and runs a protocol smoke test (appear → reply, press → reply, EOF → exit).
  - Human review: any entitlement beyond the plain sandbox. A public source repo can be required, but nothing proves the binary was built from it. Raycast and Zed avoid that by building from source themselves. KeyCrate can't, because it can't sign the result.
- **Updates:** a pull request with the new version, URL and hash. KeyCrate shows "Update".
- **Building an extension:** the [keycrate-extension skill](../.claude/skills/keycrate-extension/SKILL.md) holds the protocol, a template, and the build, sign and test steps. Anyone with Claude Code, or any LLM given that file, can write one.

## Safety model

- **Sandboxed by default.** Every extension runs in the App Sandbox.
  - Verified: a sandboxed Swift helper starts, macOS creates its container, host CPU and memory stats still work, and startup is no slower than unsandboxed.
  - KeyCrate itself stays unsandboxed. A sandboxed host forces its tools to `inherit` its sandbox, and an unsandboxed host that launches an `inherit` tool crashes it ([Apple](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app), [forums](https://developer.apple.com/forums/thread/706390)). So each tool carries `app-sandbox` alone plus an embedded Info.plist and gets its own sandbox, as System Stats does.
  - Apple's engineers call App Sandbox "not really meant" for command-line tools ([forums](https://developer.apple.com/forums/thread/669151)), so test this on every macOS beta.
- **Permissions are visible.** Entitlements beyond the plain sandbox, such as network access, are read from the signed binary into `index.json`. Browse shows them before install ("Needs: …").
- **Small blast radius.** Extensions run only while the deck is open and are killed 2 seconds after it closes. They have no UI. To open an app or URL, they ask KeyCrate.
- **Verified downloads.** Today the client checks the SHA-256 from `index.json`. Next:
  - check the code signature against the Team ID pinned in `index.json`;
  - set the quarantine attribute on the download on purpose. Files an unsandboxed app downloads itself are most likely not quarantined, so Gatekeeper never sees them. Quarantined, they get Gatekeeper's notarization and revocation checks.
  - Test how Gatekeeper treats a quarantined tool that KeyCrate starts with `Process` on macOS 26 and 27.

## Selling (paid extensions)

**Bottom line:** no mainstream merchant of record (MoR) lets a store resell other developers' extensions. That leaves two ways:
- developers sell through their own MoR and KeyCrate stays out of the sale;
- or KeyCrate becomes the seller for VAT purposes and runs Stripe Connect itself.

### Providers

| Provider | Can a store sell others' products? | Fees | Licence check from a desktop app |
|---|---|---|---|
| Stripe Connect + Tax | Yes, with payouts. Not an MoR: the platform owes the tax ([docs](https://docs.stripe.com/tax/connect)) | 1.5% + €0.25 per EEA card payment; Connect €2 per active account per month + 0.25% + €0.10 per payout; Tax 0.5% ([pricing](https://stripe.com/de/pricing)) | none built in |
| Stripe Managed Payments | No, not for platforms or marketplaces ([eligibility](https://docs.stripe.com/payments/managed-payments/eligibility)) | 3.5% on top of card fees | none |
| Paddle | No: "digital marketplaces" are banned ([AUP](https://paddle.com/support/aup/)) | 5% + 50¢ | none; add Keygen |
| Polar | No: "selling others' products … with an agreed upon revenue share" is banned ([AUP](https://polar.sh/docs/merchant-of-record/acceptable-use)) | 5% + 50¢ | **yes**, no token needed ([docs](https://polar.sh/docs/features/benefits/validate-license-keys)) |
| Gumroad | It is a marketplace itself. Each developer needs an account; KeyCrate could take part as an affiliate ([help](https://gumroad.com/help/article/333-affiliates-on-gumroad)) | 10% + $0.50 | **yes**, open verify endpoint |
| Creem | No: marketplaces are banned ([policy](https://docs.creem.io/merchant-of-record/account-reviews/account-reviews)); partner splits cost 2% | 3.9% + 40¢ | needs a secret key, so through the developer's server |
| FastSpring | Unclear: its terms cover only "a Product of Vendor" ([terms](https://fastspring.com/terms)). Ask their sales team | quote only | keys, but no validation API |
| Lemon Squeezy | No, and closed to new sign-ups; **shuts down 31 Mar 2027** ([announcement](https://www.lemonsqueezy.com/blog/saying-goodbye-to-lemon-squeezy)) | – | – |
| Dodo Payments | No: multi-vendor platforms "not supported" ([policy](https://docs.dodopayments.com/miscellaneous/merchant-acceptance)) | – | yes |
| Whop for Platforms | Yes, with sub-accounts ([docs](https://docs.whop.com/supported-business-models/platforms)). Whether Whop is the MoR for those sales isn't documented: check | – | – |

### EU VAT and DAC7

- **The deemed-supplier rule.** [Art. 9a of Implementing Regulation 282/2011](https://www.legislation.gov.uk/eur/2011/282/article/9a) is § 3 Abs. 11a UStG in German law. It presumes that a platform *taking part* in selling an electronic service bought it from the developer and resold it. KeyCrate escapes that presumption only if both hold:
  - the developer is named as the supplier on invoices, receipts and contracts;
  - KeyCrate does not authorise the payment or the delivery, and does not set the terms.
- **Court and Commission.** The EU Court of Justice upheld the rule in C‑695/20. The Commission's [explanatory notes](https://taxation-customs.ec.europa.eu/system/files/2016-09/explanatory_notes_2015_en.pdf) count an app store that "puts up an electronic service for sale" as predominantly involved. Sending "approval to commence the delivery" counts as authorising it. **So in the stay-out model KeyCrate must not gate downloads on a licence. The extension checks its own.**
- **If KeyCrate takes a commission:**
  - it owes VAT on the full price at the buyer's rate, through OSS, plus registrations outside the EU;
  - it issues the buyers' invoices and self-bills the developers;
  - its gross sales count as turnover, not just the commission.
- **Collecting and forwarding developers' money** is a regulated payment service ([§ 2 ZAG](https://www.gesetze-im-internet.de/zag_2018/__2.html)). Leave that to Stripe Connect.
- **DAC7** ([PStTG § 5](https://www.gesetze-im-internet.de/psttg/__5.html)) covers renting property, personal services, physical goods and vehicle rental. Software sales fall outside, so KeyCrate most likely has nothing to report. It would matter only for paid custom work such as bounties.

### Comparable stores

| Store | Who sells | Cut | Submission | Licence check |
|---|---|---|---|---|
| Elgato Stream Deck | Elgato, payouts through Stripe Connect; MoR not documented | 30% | packaged plugin, review of every version, Elgato adds DRM | purchase check + DRM |
| JetBrains | JetBrains sells, handles tax, self-bills EU developers | 15% | binary signed by the author and the Marketplace | `LicensingFacade` |
| Figma | "disclosed commercial agent" that may collect tax | 15% | approved sellers only | `figma.payments.status` |
| Obsidian | "not a store": developers sell elsewhere and label plugins Paid | 0% | GitHub releases, automated scan | the developer's own |
| Alfred | free only | – | binaries signed and notarized by the author | – |
| Raycast, Zed | free only | – | source in a public repo, built by their CI | – |

### Phases

1. **Free extensions only (next).**
   - Infrastructure: a GitHub registry only.
   - Extensions: signed and notarized by their developers, with SHA-256 and Team ID pinned in the index.
   - No payment provider, no VAT, no DAC7.
2. **Paid extensions, KeyCrate stays out of the sale (Obsidian's model).**
   - The manifest gets a price and a buy URL. Browse shows "Buy", which opens the developer's own checkout in the browser.
   - The extension checks its own licence. KeyCrate blocks nothing and takes no cut of sales.
   - Best fit is **Polar**, whose licence check works from a desktop app without a secret. Gumroad, Paddle with Keygen, and Creem (with a server) also work.
   - A flat listing fee, or an affiliate cut through Gumroad or Creem, is *plausibly* a business-to-business referral fee. A Steuerberater must confirm that.
3. **Full revenue-share marketplace.**
   - KeyCrate accepts being the deemed supplier.
   - Stack: Stripe Connect with destination charges, Stripe Tax Complete, OSS registration, a Steuerberater, and self-billing as JetBrains does.
   - The usual cut is about 15%. The DSA's extra marketplace duties don't apply to micro and small enterprises ([Art. 29](https://www.springlex.eu/en/packages/dsa/dsa-regulation/article-29/)).
   - Whop for Platforms is the only MoR-like alternative found; check its terms first.

**Uncertain or possibly outdated:**
- Elgato's and Whop's MoR status, and FastSpring's terms.
- Polar's plans, which changed in 2026.
- The Lemon Squeezy shutdown, news of 19 Nov 2026.
- Gatekeeper's handling of quarantined tools on macOS 26 and 27.

None of this is tax advice.

## Decisions needed

1. **Signing:** extensions signed and notarized by their developers, with Team IDs pinned. *Recommended.* It's the only option Apple's agreement allows that keeps notarization.
2. **Paid extensions:** start with phase 2 (developers' own MoR, Polar first). *Recommended.* Phase 3 only with real volume and a Steuerberater.
3. **Registry home:** a public GitHub repo. Creating it is public, so it waits for your OK.
4. **Open source:** not blocking; see below.

## Free app, maybe open source

- **Free app:** distribute as a Developer ID–signed DMG with Sparkle updates, optionally also as a Homebrew cask. There are no license checks in KeyCrate itself.
- **Open in any case:** the protocol, the skill and the registry. Developers need them, and openness builds trust for an app that runs third-party code.
- **Opening the app source** changes nothing in this design. In phase 2 each extension checks its own licence, and KeyCrate must not gate downloads anyway (see EU VAT), so the client has no licence logic to strip out.
