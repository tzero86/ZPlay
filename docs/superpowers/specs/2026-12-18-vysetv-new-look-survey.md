# VyseTV "new look" (da788f5) - porting survey for ZPlay

Source: VyseTV da788f5 (135 files, +2595/-2475) plus the design bits of 0d38875 (none: it is search, music, subtitles; nothing visual to port). Written 2026-12-18. Survey only, nothing edited.

## 1. Design rules of the new look

**Black pages, the artwork is the colour.** `blackScheme` replaces the navy scheme: surface #000000, containers 0D0D0F / 141416 / 1D1D20 / 29292D (neutral, no blue cast), onSurface F6F6F8, onSurfaceVariant B1B1B8, outline 85858D. `_onBlack()` forces these neutrals onto every scheme (seeded themes, Material You, TV scheme), so a theme can only change accents. The old full-page theme haze (`VyseColors.haze`, shell `_AmbientGlow`) is deleted.

**Ambient light (widgets/ambient.dart, 336 lines, new).** `Ambient` wraps a page; `Ambient.show(ctx,url)` / `LitBy(art:, child:)` say what the page is about; `Ambient.lend` lets a hovered card lend its art (260 ms delay in, 700 ms out so row sweeps do not flicker); `Ambient.base` returns transparent inside an Ambient, page colour elsewhere.
- Bake (`AmbientBake`): art decoded 64 px wide via ResizeImage(CachedNetworkImageProvider), drawn once into a 128x96 ui.Image: cover-crop, gaussian blur sigma 13, colour matrix saturation x1.7, then a vertical dim gradient (3 stops at 0/.45/1) in the base colour. Dim comes from `dimFor(brightness)`: top alpha = clamp(1 - 0.15/brightness, .54, .88), mid = top+(1-top)*.32, foot = top+(1-top)*.8. So any art ends up at most ~15% bright at the top and darkest where text sits. Light app: fixed dim [.74,.82,.94].
- Cost: one stretched 48 KB picture painted with `drawImageRect` (FilterQuality.low) inside a RepaintBoundary; no live blur/gradient/saveLayer. LRU of 40 bakes keyed (url, base colour); `held()` gives an already-made bake synchronously so a page's first frame is lit. Cross-fade 900 ms (two images, opacity); setState is deferred to post-frame if called during build.
- TV/low-end: `Lean.on` (TV, or user setting) skips the fade (instant swap) and ignores `lend` entirely (focus moves every press). `Lean.weak` only affected the old glow, which is gone. Failed fetch keeps the previous light.
- Tests: test/ambient_test.dart (dimFor bounds only).

**Corners (core/look.dart).** tag 8, chip 12, control 16, card 18, panel 26, sheet 34 (ZPlay posters are 10, sheets 20, so everything grows). `Look.inside(outer, gap) = (outer-gap).clamp(4, outer)`: a child in a rounded panel takes the panel radius minus the padding, so corners stay concentric. Dialog 30, popup menu 22, tooltip 12, bottom sheet top 34, floating nav bar 26, hero frame 34 (phone 30, TV 24), details art frame 34 (TV 22).

**Fills, not outlines.** `VyseColors.stroke`/`strokeHi` became fully transparent constants (so ~all existing call sites vanish without editing, keeping layout). `Look.fill` = ink@.07, `fillHover` .13, `fillStrong` .18, `fillFor(lit)`. Buttons: ink@.12 / .24 hover; outlined TV buttons became ink@.13 fills; chips ink@.09 (selected .22 with a Visor). Opaque overlays use `surfaceHi`. Shadows and hover glows removed (`focusGlow` default false; primary-button hover BoxShadow deleted); `SkeletonBox` radius 18.

**The Visor (look.dart, ~35 lines).** A 22x3 accent capsule (`Visor(on, length, thickness, axis, color)`) that grows from its centre via AnimatedContainer (320 ms easeOutCubic) when `on`. Used for: details/detail tabs underline (replaced 2 px bar), phone bottom-nav active item (18 px), TV segmented chip selected (vertical, 4 px, left edge, hidden while focused). Desktop side rail: a 4x24 accent slit at the window's left edge gliding to the selected row (420 ms), replacing the tinted capsule; active icon is no longer accent-coloured, only brighter. Section headers lost their small accent bar; headings use `Look.heading` 21/w700/-.55.

**Focus ring.** `focusBorderWidth` 2 -> 3 (it is now the only line on the page); glow off by default; card radius 12->16 in TV widgets.

**Typography.** `Look.display(size)` w800 tight (-3.8% tracking), heading 21 w700, headingSmall 18, label 14 w600. Inter shipped as 4 files (Regular/Medium 500/SemiBold 600/Bold 700, ~325 KB each, OFL text included) and google_fonts dropped; TV theme also gets 'Inter' in VyseTV's own style.

**Themes as accents.** `AppTheme.glow` removed; ids unchanged so saved choices keep their colour; names/blurbs reworded ("Cinema red"); only primary, onPrimary, containers differ. Solid style kept (Material You / mono) but forced onto black surfaces.

**Home hero.** The full-bleed hero became a framed picture (`HeroCarousel.frame()` insets: rail+10 left, top chrome+14, 22 right, 20 bottom; corner Look.sheet) with Ambient lit by the current slide's backdrop; poster column removed (`_FoldingPoster` deleted); a `_ComingUp` strip of next-slide thumbnails (desktop >=1000 px, not TV); scrims lighter on the left (.5/.26), darker foot (.8/.5), always black not page colour; immersive mode morphs frame inset and corner to 0. Cards: `RowLight` (pointer-only) darkens the other cards in a row while one is hovered and lends its art; `OutlineCard` loses its white outline, gets `art:` param; row spacing 10->14, bottom padding bigger. Details page: `_ArtFrame` (16:9, undimmed, 1.08->1 settle over 1.4 s, none on Lean) beside the info; page wrapped in `LitBy`; the full backdrop, measured-block layout (`_MeasureSize`) deleted.

## 2. File map: VyseTV -> ZPlay

| VyseTV change | ZPlay counterpart | Verdict |
|---|---|---|
| core/look.dart (new) | lib/services/theme/design_tokens.dart (ZplayRadius, ZplayOpacity, ZplayType) | Adapt: add radius steps + fill tokens + Visor widget here; ZPlay already has token layer, do not add a parallel Look class. |
| core/theme.dart blackScheme/_onBlack | lib/services/theme/app_theme_service.dart (`ZplaySurfaces` bg 0A0D12 / surface 111621 / raised 161C29, accent-only palettes) | Close in concept (accent-only picker exists already); port just changes three constants to neutral black ramp. Easy. |
| VyseColors.stroke -> transparent | `ZplayTokens.borderSubtle/Default/Strong`, `hairline` (design_tokens ~l.510-540; 462 call sites) | Same trick works: derive them transparent in one place. 388 raw Border.all/BorderSide in 98 files remain manual. |
| widgets/ambient.dart | widgets/common/animated_ambient_background.dart (363 lines, drifting orbs/aurora, custom wallpaper, `SurfaceBudget`) and baked_gradient.dart | Different. ZPlay's is live-painted orbs; 11+ pages wrap it. Port Ambient as a new widget; keep wallpaper feature as an override. Needs adapting: image provider (AppImageCache.manager), hotlink headers, `Lean` -> DeviceProfile.isTelevision / DpadPlatform.reducedMotion / SurfaceBudget. |
| shell.dart (visor rail, floating nav) | shell/side_rail.dart (273), app_shell.dart, shell_rail.dart, now_playing_bar.dart | Adapt: side_rail has per-item fill + _radius; swap for sliding slit. Mobile bottom bar location to confirm. |
| tv.dart / common.dart (buttons, chips, glow off) | widgets/common/pill_button.dart, segmented_tabs.dart, tab_strip.dart (underline at ~l.348), interactive_physics_button.dart, focusable_card.dart | Adapt per widget; tab_strip underline -> Visor is simple. |
| focus_theme.dart width 3 | lib/dpad/focus_theme.dart (width 2, glow consts, VyseTV annotated) | Direct: one constant, plus disable glow overlay default. |
| hero_carousel.dart | widgets/home/hero_banner.dart (3116 lines, HeroSlide, _HeroPosterCard, scrims already "VyseTV _Scrims") | Same ancestry, heavily extended. Port frame/inset, corner morph, scrim values, ambient hook; poster card removal is optional. Highest effort single file. |
| media_rows.dart (RowLight, OutlineCard, radius 18) | widgets/common/card_focus_expansion.dart (1061; has BoxShadow ~l.844), card_poster_frame.dart (shadows ~l.194-220, 396), section_header.dart, hover_scroll_rail.dart | Needs adapting: ZPlay cards expand on focus with shadows; remove shadows, new radius, add RowLight for pointer only. |
| details_page.dart / anime_details / person | pages/details/details_page.dart (2300, backdrop at l.932, BackdropFilter l.881/2074), pages/anime/anime_details_page.dart, anime_arabic details | Adapt; ZPlay's has cinematic persistent backdrop and logo/title - replace by LitBy + art frame. |
| home_page.dart | pages/home/home_page.dart (2083), home_chrome_metrics.dart | Small: hero height .9->.86, skeleton framed. |
| continue_watching, my_list, history, discover, search, downloads | widgets/home/continue_watching_slider.dart, pages/my_list, library, discover, search, downloads | By hand, mostly borders/radii. |
| music / party / telegram / servers / profile (VyseTV-only, ~70 files) | settings pages (23 files with borders), music (1) | Only radius/outline sweep applies; no party/telegram counterparts. |
| player chrome, menus, sources, subtitle sync | widgets/player/* (19 files with borders), player_panel_kit.dart | Optional last stage: radii + fills only; keep video overlays unlit. |
| pubspec fonts Inter, drop google_fonts | pubspec: Poppins 400/500/600/700 bundled; no google_fonts; `_fontFamily='Poppins'` repeated in ~25 lib places (app_theme_service sub-themes) | Typeface swap is optional; weights already real. If wanted, copy 4 Inter TTFs + OFL and change one constant. |

## 3. Risks for ZPlay

- **Android TV cost.** Bake is cheap at rest, but a bake does a 13-sigma blur plus toImage on the raster thread per new art; on weak boxes do it only for hero/details (not lend). Honour DeviceProfile.isTelevision and DpadPlatform.reducedMotion: instant swap, no lend. Removing shadows/glows is a net win. Tab/row focus must not trigger ambient changes. Keep the 40-entry cap (48 KB each ~2 MB).
- **ZPlay has far more surface than VyseTV:** Live TV (IPTV, matches, portals: 10 files with borders), books (4), manga (6), audiobooks, anime, adult, calendar, AI quiz, settings (23). None are in the diff; they need Ambient decided per page (default plain black) and a manual outline/radius sweep. Recommend pages without an art subject stay plain black, not ambient.
- **Existing AnimatedAmbientBackground** is used by 11+ pages and offers user wallpaper + "ambient lights" setting (HomePageSettings.enableAmbientLights). Dropping it breaks that feature; the new light must coexist (setting off => plain black; wallpaper => wallpaper wins).
- **Theme picker.** ZPlay already restricts palettes to accents (ZplaySurfaces); users keep their ids, so migration is cheap. Teal-tinted bg 0A0D12 -> pure black changes everyone's look; consider that "bone"/high-contrast palettes were designed against the current ramp.
- **Contrast without outlines.** Tab strips, text fields, disabled buttons and badges currently rely on 0.08 hairlines; with transparent strokes they need fills or they vanish. 388 hand-written borders remain.
- **Radii.** ZPlayRadius.card 10 was deliberately crisp; going to 18 changes poster density and the card-focus expansion geometry (card_focus_expansion computes clip radii) - test focus ring alignment.
- **Hero is 3116 lines** with trailers, logo slots, per-form-factor layout and "_HeroPosterCard"; framed hero changes metrics used by home_chrome_metrics and the D-pad scroll-reveal.
- **Files modified in the working tree right now:** hero_banner, side_rail, app_shell, card_focus_expansion, player widgets, books/iptv pages - stage after those land.
- Tests: d-pad goldens/guards (focus ring width, radius) will need updating; PlayerScreen cannot be pumped, keep logic in pure helpers (dimFor is one).
- Licence: ambient.dart, look.dart (Visor), theme constants are GPL-3 VyseTV code: keep the attribution header.

## 4. Suggested staging

1. **Tokens and surfaces (lowest risk).** Neutral black ramp in ZplaySurfaces; add Look-style radius steps, fill tokens, `inside()` to design_tokens; make tokens.border* transparent (or fill-equivalent); focus ring 3 px, glow off; dialog/sheet/popup/tooltip radii in app_theme_service. Update focus/token tests only.
2. **Visor + chrome.** Visor widget; side_rail slit, tab_strip / segmented_tabs underline, phone bottom bar, section-header accent bar removed; heading type styles. Buttons/chips as fills (pill_button, interactive_physics_button).
3. **Cards.** Remove shadows/outlines from card_poster_frame and card_focus_expansion, new radius, row spacing; RowLight (pointer only). Check focus alignment on TV.
4. **Ambient light.** Port ambient.dart (+ bake, dimFor test), wire into Home and Details only; honour Lean-equivalents; coexist with AnimatedAmbientBackground/wallpaper/setting. Other pages stay black.
5. **Framed hero + details art frame.** hero_banner frame/corner/scrims/ComingUp, details page art frame replacing the full backdrop, home height tweak. Biggest and most visual; stage after the hero/shell edits in the tree are committed.
6. **Sweep.** Remaining pages by hand (Live TV, books, manga, audiobooks, anime, library, settings, player menus): outline removal (388 sites), radii, fills; optionally Inter in place of Poppins (4 TTFs + OFL, one constant) as its own commit.
