# KeyCrate marketplace: plan

**Built so far:**
- Extensions are WebAssembly modules (WASI 0.1) that run inside KeyCrate, with WasmKit, while the deck is open and for a moment when KeyCrate readies it. KeyCrate's own keys (apps, links, audio, keyboard layout, emoji, system stats) are bundled extensions of the same kind.
- They open things and change the volume or keyboard layout only after a press of one of their keys.
- The registry is its own repository, [keycrate-marketplace](https://github.com/sarensw/keycrate-marketplace). CI builds each extension from its source and publishes `index.json` plus one zip each on GitHub Pages.
- In the app: Browse with search, install, update and remove. A download must match its SHA-256 from `index.json`, and an install asks first if the extension connects to anything.

**Not built yet:**
- A signature over `index.json`, for mirrors or a second registry.
- Revoking a published extension from installed copies.
- Paid extensions.

## How it fits together

```
developer ── pull request: extensions/<id>/ with manifest.json and source (Rust or Go) ──▶ keycrate-marketplace
                                                                                                  │ CI: build to WebAssembly,
                                                                                                  │     check the manifest
                                                                                                  │ maintainer: read the source
                                                                                                  ▼ merge
                                                            GitHub Pages: index.json + <id>-<version>.zip
                                                                                                  │
KeyCrate ── Settings ▸ Extensions ▸ Browse ── search ── agree to its network list ── install ─────┘
         └─ verify SHA-256 ─▶ ~/.config/keycrate/extensions/<id>
```

The registry is static files and costs nothing to host. The `registry` key in config.json points KeyCrate at another one.

## Publishing (free extensions)

- **No Apple account needed.** A WebAssembly module isn't native code: nothing to sign or notarize, and the same file runs on every Mac. KeyCrate itself is the only thing Apple signs.
- **Built from reviewed source.** Like Raycast and Zed, the marketplace builds what it publishes, so the module is the reviewed source. Rust and Go build in CI; other languages need their toolchain added to the workflow.
- **Submit = pull request** that adds or changes `extensions/<id>/`. CI runs `scripts/build.py`: it builds the module and checks the manifest (id, version, actions, settings, network entries). A maintainer reviews the source, above all what it sends where.
- **Updates:** a pull request that raises `version`. KeyCrate shows "Update", and asks again only if the new version connects to more.
- **Building an extension:** the [keycrate-extension guide](../.claude/skills/keycrate-extension/SKILL.md) holds the protocol, templates in Rust and Go, and `keycrate check`. Anyone with Claude Code, or any LLM given that file, can write one.

## Safety model

- **Sealed off by default.** An extension runs in WasmKit's interpreter inside KeyCrate. It sees only its own memory, its stdin and stdout, and its own `/data` folder. It has no sockets and no other files.
- **Network by permission.** It reaches the network only through KeyCrate's `http` request, and only the hosts its manifest lists under `network` (`local` for the user's own network). Redirects are held to the same list. Browse and `keycrate install` show the list and ask before installing; an install also checks that the package's list matches the listing's.
- **Limits.** 256 MB of memory per extension. After the deck closes, an extension finishes what a press started, gets EOF once it's quiet (at the latest after 10 seconds), and is stopped 2 seconds later if it hasn't ended.
- **Verified downloads.** Over HTTPS, checked against the SHA-256 in `index.json`.
- **What's left to trust:** the source review. An extension can send what it knows (its settings, its `/data`, CPU and memory numbers) to the hosts it lists.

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
   - Extensions: WebAssembly, built by the marketplace from reviewed source, with their SHA-256 in the index.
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

None of this is tax advice.

## Decisions needed

1. **Paid extensions:** start with phase 2 (developers' own MoR, Polar first). *Recommended.* Phase 3 only with real volume and a Steuerberater.
2. **Open source:** not blocking; see below.

Decided: extensions are WebAssembly built by the marketplace from source, so nothing needs Apple signing (#71). The registry is the public repo [keycrate-marketplace](https://github.com/sarensw/keycrate-marketplace).

## Free app, maybe open source

- **Free app:** distribute as a Developer ID–signed DMG with Sparkle updates, optionally also as a Homebrew cask. There are no license checks in KeyCrate itself.
- **Open in any case:** the protocol, the skill and the registry. Developers need them, and openness builds trust for an app that runs third-party code.
- **Opening the app source** changes nothing in this design. In phase 2 each extension checks its own licence, and KeyCrate must not gate downloads anyway (see EU VAT), so the client has no licence logic to strip out.
