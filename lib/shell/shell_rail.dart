import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/theme/design_tokens.dart';
import '../widgets/common/focusable_card.dart';
import '../widgets/common/visor.dart';
import 'app_shell.dart';
import 'app_shell_scope.dart' show ShellPageAction;

/// The app's only navigation control.
///
/// The shell owns navigation, so nothing below it may draw a rail, bar, drawer
/// or dock. That is the point of the rewrite: the old design let every page
/// mount its own floating dock, which is how the app ended up with four
/// competing navigation models (the dock, Home's app-bar icons, Home's filter
/// tabs, and Music's private sidebar), with Anime reachable from two of them.
///
/// **Search is a row on every form factor**, including desktop, where the
/// prototype drew a search field at the head of the content. A shell-level field
/// would stack a second bar on top of each page's own header, because every slot
/// page keeps its own top bar and its own `Scaffold`. Search therefore stays one
/// affordance in the bar, and the desktop keyboard map (`Ctrl+K`) is what makes
/// it fast there.
///
/// The bar reserves its own space: its height is pinned, and on tablet, desktop
/// and television the shell charges the slot pages exactly that height as their
/// top [MediaQuery] padding (`_AppShellState._layout`), so no page needs padding
/// of its own to clear the shell. The top bar is painted *over* the page rather
/// than above it, which is why it can dissolve into whatever the page paints at
/// its top ([blend]); the phone's bottom bar is below the page and never does.
/// Tablet, desktop and television get the prototype's sidebar-free **top bar**;
/// the phone keeps its bottom bar, which is also what the prototype shows (it
/// hides the top navbar on a phone).
class ShellRail extends StatelessWidget {
  const ShellRail({
    super.key,
    required this.current,
    required this.onSelect,
    required this.onLiveTv,
    this.liveTvSelected = false,
    this.autofocus = false,
    this.blend = 0,
    this.pageActions,
  });

  /// Icons the current page lends to the capsule - see
  /// `AppShellController.pageActions`. Desktop and tablet only.
  final ValueListenable<List<ShellPageAction>>? pageActions;

  final ShellSlot current;
  final ValueChanged<ShellSlot> onSelect;

  /// Whether the Live TV row - not Browse's - is the destination the user
  /// chose.
  ///
  /// The row opens Browse with Browse's Live TV vertical already selected, so
  /// the slot cannot say which of the two rows was pressed, and the bar used to
  /// underline Browse for a press on Live TV: a mark reporting a destination
  /// nobody asked for. The shell tracks the choice (`AppShellState._liveTvSelected`)
  /// and clears it when any other row is chosen.
  final bool liveTvSelected;

  /// The Live TV shortcut: Browse with its `liveTv` vertical selected.
  ///
  /// Not a [ShellSlot], because it is not a page of its own - the shell routes it
  /// to Browse and lets Browse choose the vertical
  /// (`AppShellController.goBrowseVertical`). The bar draws it next to Browse
  /// because that is where it lands.
  final VoidCallback onLiveTv;

  /// Give the selected row the shell's starting focus.
  ///
  /// On the selected row and not the first one, because selection is the one
  /// state the rail already draws at ten feet: a remote that lands on a row
  /// which is not the slot the user is on is reading a control that disagrees
  /// with the page beside it.
  ///
  /// The caller decides, because only it knows the form factor. A television
  /// needs somewhere to start; a pointer device does not, and an autofocused
  /// row there is a ring the user never asked for.
  final bool autofocus;

  /// How far the bar has dissolved into the page behind it, 0 to 1.
  ///
  /// 0 is the ordinary bar: the surface fill, the hairline under it, nothing
  /// else. 1 is the bar resting on the page's own canvas - Home's hero artwork,
  /// Browse's header, a Settings background - with no fill and no hairline at
  /// all, just a soft top scrim and the shadow its glyphs and names carry; the
  /// values between are the fill and the hairline fading back in as the page
  /// scrolls away from its top. Home's own control row makes exactly the same
  /// move over the smaller band it owns (`_GlassAppBar`), on the same distance,
  /// so the two settle together rather than one lagging the other.
  ///
  /// The shell computes it, not the bar, and it does so for every slot: the
  /// shell wraps the slot pages in a `NotificationListener` and derives this from
  /// the visible slot's own scroll offset (`_AppShellState._onScrollNotification`),
  /// so no page has to publish anything for its bar to blend. It is a plain value
  /// rather than an animation because the shell reports the scroll it is told
  /// about, and it only ever matters to [_topBar]: the phone's bottom bar sits at
  /// the foot of the page, where there is never anything but the page's own
  /// background under it.
  final double blend;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context);
    return _bottomBar(context, inset);
  }

  /// Phone: the same five rows laid out horizontally.
  Widget _bottomBar(BuildContext context, EdgeInsets inset) {
    final tokens = context.tokens;
    return SizedBox(
      // The shell places this flush with the bottom edge and does not wrap it in
      // a `SafeArea`, so the home indicator inset is added to the pinned 64 px
      // rather than taken out of it.
      height: ZplaySpacing.s64 + inset.bottom,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surfaceRaised,
          // The content is above the bar, so the hairline is on its top edge.
          border: Border(top: tokens.hairline),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            ZplaySpacing.s8 + inset.left,
            ZplaySpacing.s8,
            ZplaySpacing.s8 + inset.right,
            ZplaySpacing.s8 + inset.bottom,
          ),
          child: Row(
            spacing: ZplaySpacing.s4,
            children: [
              for (final slot in ShellSlot.values)
                Expanded(
                  child: _row(
                    context,
                    slot,
                    television: false,
                    height: ZplaySpacing.s48,
                    // The bottom bar never blends: it sits at the foot of the
                    // window with the page above it, so there is never page art
                    // under a row here.
                    blend: 0,
                    // And it has no Live TV row: a phone's five rows are the five
                    // slots, so Browse keeps the mark on this bar whatever the
                    // bar above drew. Without this, a desk window dragged down to
                    // a phone width would keep Live TV in mind and mark nothing.
                    liveTvRowDrawn: false,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ShellSlot slot, {
    required bool television,
    required double height,
    required double blend,
    bool showLabel = false,
    bool liveTvRowDrawn = true,
  }) {
    final chrome = _slotChrome(context, slot);
    final marked = _marksSlot(slot, liveTvRowDrawn: liveTvRowDrawn);
    return _RailRow(
      label: chrome.label,
      icon: chrome.icon,
      selected: marked,
      television: television,
      height: height,
      showLabel: showLabel,
      blend: blend,
      // Only the selected row claims the starting focus, so the shell's
      // autofocus cannot land on two rows at once when the bar is rebuilt.
      autofocus: autofocus && marked,
      onTap: () => onSelect(slot),
    );
  }

  /// Whether [slot]'s row carries the bar's "you are here" mark.
  ///
  /// Browse's row gives the mark up while the Live TV row is the destination the
  /// user chose, because both rows open the same page and only one of them names
  /// how they got there: the mark is the answer to "which destination did I
  /// pick", and underlining Browse after a press on Live TV answers it wrong.
  bool _marksSlot(ShellSlot slot, {required bool liveTvRowDrawn}) =>
      slot == current &&
      !(liveTvRowDrawn && liveTvSelected && slot == ShellSlot.browse);

}

/// One row: the whole hit target, including its label.
///
/// Label and icon arrive already resolved rather than as a [ShellSlot], so the
/// bar's two kinds of row, a slot and the fullscreen toggle, share one look
/// instead of drifting apart as two near-identical styles. The same widget draws
/// the phone's icon-only bottom rows and the top bar's labelled ones, so the two
/// nav shapes cannot drift in behaviour.
class _RailRow extends StatelessWidget {
  const _RailRow({
    required this.label,
    required this.icon,
    required this.selected,
    required this.television,
    required this.height,
    required this.blend,
    required this.onTap,
    this.autofocus = false,
    this.showLabel = false,
  });

  final String label;
  final IconData icon;

  /// Passed straight to [FocusableCard]; see [ShellRail.autofocus] for why only
  /// one row in a bar ever sets it.
  final bool autofocus;

  final bool selected;
  final bool television;
  final double height;

  /// Draw the name beside the glyph instead of glyph-only.
  ///
  /// True in the top bar, which has the width for names at every form factor it
  /// serves; false in the phone's bottom bar, which is five rows across one
  /// window and has no room for five names.
  final bool showLabel;

  /// How far the bar behind this row has dissolved into the page art; see
  /// [ShellRail.blend]. The row does not change shape with it: only the shadow
  /// under the glyph and the name comes and goes, because that is the whole of
  /// what a fill and a hairline were doing for legibility.
  final double blend;

  final VoidCallback onTap;

  /// The shadow the glyph and the name take while the bar blends over art.
  ///
  /// Constant rather than turning with the blend, and the same one Home's own
  /// control row carries over its hero (`_GlassAppBar`): the shadow's job is to
  /// separate a 0.9-white mark from *any* frame, which a value that faded with
  /// the scrim would not do at the top, where the fill is gone entirely. 0.6
  /// black under it clears WCAG AA over the artwork these bars sit on.
  static const Shadow _overArtShadow = Shadow(
    color: Color(0x99000000),
    blurRadius: 6,
    offset: Offset(0, 1),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final tooltipMessage = label;
    // Only while blending, so an opaque bar's glyphs and names are painted
    // exactly as they were before there was a blend.
    final shadows = blend > 0 ? const <Shadow>[_overArtShadow] : null;
    // Collapsed when the platform asks for reduced motion, per the guidance on
    // [ZplayMotion]: the curve stays, the duration does not.
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : ZplayMotion.base;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      // Own the whole row: without excluding the descendants the icon and the
      // label are announced as separate items with no button or selected state
      // on either, and the tap action would be dropped along with them.
      excludeSemantics: true,
      onTap: onTap,
      child: FocusableCard(
        onTap: onTap,
        autofocus: autofocus,
        builder: (context, state) => AnimatedContainer(
          duration: duration,
          curve: ZplayMotion.standard,
          height: height,
          // Only a labelled row pads horizontally. A bottom-bar row is the
          // glyph alone and keeps none, so it stays exactly the shape it
          // shipped with; a top-bar row pads so the name does not touch the
          // row's own reserved edge.
          padding: showLabel
              ? const EdgeInsets.symmetric(horizontal: ZplaySpacing.s12)
              : null,
          decoration: BoxDecoration(
            // **No row paints a fill.**
            //
            // The destinations are an overlay on the page under them rather
            // than controls sitting on it, and a bar of filled or outlined
            // destinations reads as a row of buttons however quiet the
            // colours are. Selection is carried by the accent bar under the
            // name ([_underline]) or, on the phone's icon-only bottom bar,
            // by the visor above the glyph, and by the icon's own brightness.
            color: Colors.transparent,
            borderRadius: _radius,
            // **Reserved on a television, painted by nothing.**
            //
            // Flutter reserves a border's width whether or not the border is
            // painted, so a row that drops its border is 4 dp narrower than
            // one that keeps it, and the glyph - centred in that box - moves
            // the moment the row is selected. A transparent border reserves
            // the space and paints nothing, so the box is identical in every
            // state, and the focus ring is left as the only line the row
            // ever draws: a second edge beside the focus ring is the ghost
            // border inside the shape.
            //
            // A pointer form factor never reserved one and still reserves
            // none.
            border: television
                ? Border.all(
                    color: Colors.transparent,
                    width: ZplaySpacing.s2,
                  )
                : null,
          ),
          // Glyph only in the phone's bottom bar, name only in the top bar.
          //
          // The old ten-foot side rail was icons only, and the reasoning was
          // sound: at ten feet a glyph alone is a guess. It does not survive
          // a narrow vertical strip, where the name costs a third of the
          // rail's width and truncates on a 960 dp canvas. A horizontal bar
          // has the width to spend on the name, and the selected row carries
          // an underline instead of a second icon, so [showLabel] decides
          // rather than the form factor.
          //
          // Either way the name survives for a screen reader (the `Semantics`
          // above) and for a pointer (the tooltip).
          child: Tooltip(
            message: tooltipMessage,
            // The accent bar is anchored to the *name's* box rather than to
            // the row's, so it needs a parent with a box of its own: a `Stack`
            // around the name alone, whose `Positioned` children cannot alter
            // it. The name carries the bar, not the row, so the row keeps the
            // width it had and the bar cannot widen it, crowd the name or move
            // the glyph.
            child: showLabel
                ? Center(
                    child: Stack(
                      alignment: Alignment.bottomLeft,
                      children: <Widget>[
                        // Text only: the icon repeated the name it sat beside,
                        // and two marks for one destination is the busiest
                        // the bar ever looked. The glyph is still the compact
                        // bar's whole row, where there is no name to read.
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: ZplaySpacing.s4,
                          ),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ZplayType.label
                                .toStyle(color: _labelColor(tokens, state))
                                .copyWith(shadows: shadows),
                          ),
                        ),
                        _underline(tokens, duration),
                      ],
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      // VyseTV's phone bar marks the active row with a slit
                      // above the glyph (lib/core/look.dart, GPL-3.0, Ayman).
                      Visor(
                        on: selected,
                        length: 18,
                        color: tokens.accent,
                      ),
                      const SizedBox(height: ZplaySpacing.s4),
                      _icon(icon, tokens, state, shadows),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// The one glyph size, so the gap between the glyph and the name has one
  /// definition as well.
  static const double _glyph = ZplaySpacing.s24;

  /// The gap between the name's line box and the accent bar under it.
  ///
  /// The bar is `Positioned` inside the same `Stack` as the name, so this is the
  /// only vertical arithmetic there is: the name is padded by this much at the
  /// bottom and the bar sits at the stack's own edge. A bar hung *past* that
  /// edge - which is what a negative `bottom` does - is drawn outside the stack
  /// and clipped away, and is why the bar measured at exactly the right rect on
  /// the television and still never appeared.

  Widget _icon(
    IconData icon,
    ZplayTokens tokens,
    CardInteraction state,
    List<Shadow>? shadows,
  ) => Icon(
    icon,
    // One size for every form factor. The ten-foot chrome used to draw 32 px
    // inside a 64 dp row in an 88 dp rail, which is the whole of what the user
    // called wasted space; 24 matches the reference app's ~22 px glyphs and the
    // pointer chrome this already shipped.
    size: _glyph,
    color: _iconColor(tokens, state),
    // Null unless the bar is over art, so an opaque bar paints the plain glyph
    // it has always painted.
    shadows: shadows,
  );

  /// The row's focus-ring radius: a crisp rectangle around a name, or the
  /// phone's small square around a glyph.
  ///
  /// [showLabel] is the discriminator because the top bar is the only bar that
  /// draws names; a pill around a single word was the last rounded shape left
  /// in the menu after the tiles were tightened. The phone's bottom rows keep
  /// [ZplayRadius.smAll] so their wash and ring stay one shape.
  BorderRadius get _radius => showLabel ? ZplayRadius.xsAll : ZplayRadius.smAll;

  /// The selection mark for a labelled row: a short accent bar under the name.
  ///
  /// `Positioned`, so it is decoration over the name rather than part of it. It
  /// cannot widen the name, push it off centre or move the row, which is why it
  /// can exist on the selected row without that row changing shape. It is
  /// full-bleed across the name's width - `bottom` is the only inset that is not
  /// a zero - so a name that has been ellipsised brings its shorter bar with it.
  ///
  /// [ZplayMotion] drives the change. Losing selection collapses the bar to
  /// nothing and gaining it grows one out of the name's centre, so the accent
  /// travels between rows instead of blinking out here and back in there. The
  /// app has no reduced-motion branch here, so [ShellRail]'s
  /// `disableAnimations` check collapses the duration and keeps the curve.
  Widget _underline(ZplayTokens tokens, Duration duration) => Positioned(
    left: ZplaySpacing.s0,
    right: ZplaySpacing.s0,
    bottom: ZplaySpacing.s0,
    child: TweenAnimationBuilder<double>(
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: ZplayMotion.emphasized,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(
          scaleX: t,
          alignment: Alignment.center,
          child: child,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(color: tokens.accent),
        child: const SizedBox(height: ZplaySpacing.s2),
      ),
    ),
  );

  /// The glyph is neutral in every state.
  ///
  /// It used to take the accent on the current slot. That put the brand hue on
  /// the smallest mark in the bar, where it is least legible, and marked
  /// selection twice; the accent bar under the name - or the visor above the
  /// glyph on the phone's bottom bar - is the mark now. The selected row and a
  /// row the pointer or the remote is on both brighten, so either input family
  /// can see where it is.
  Color _iconColor(ZplayTokens tokens, CardInteraction state) =>
      selected || state.highlighted ? tokens.textPrimary : tokens.textSecondary;

  /// The name is the brightest thing on the current row and the dimmest on a
  /// resting one: the accent says which destination, the brightness says which
  /// words. A pointed-at row reads like the current one, for the same reason
  /// the glyph does.
  Color _labelColor(ZplayTokens tokens, CardInteraction state) =>
      selected || state.highlighted ? tokens.textPrimary : tokens.textSecondary;
}

/// Label and icon per slot. Kept out of the enum: the enum is the shell's
/// routing vocabulary and should not carry display strings. The name comes
/// from the active bundle, so the bar follows the app's language; the icon
/// does not, because it is language-neutral.
({String label, IconData icon}) _slotChrome(
  BuildContext context,
  ShellSlot slot,
) {
  final l10n = l10nOf(context);
  return switch (slot) {
    ShellSlot.home => (label: l10n.navHome, icon: Icons.home_rounded),
    ShellSlot.browse => (label: l10n.navBrowse, icon: Icons.grid_view_rounded),
    ShellSlot.search => (label: l10n.navSearch, icon: Icons.search_rounded),
    ShellSlot.library => (label: l10n.navLibrary, icon: Icons.bookmark_rounded),
    ShellSlot.settings => (
      label: l10n.navSettings,
      icon: Icons.settings_rounded,
    ),
  };
}

