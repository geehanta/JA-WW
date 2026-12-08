// ---------------------------------------------------------------------------
// common.dart
//
// Small reusable building blocks that give the app its consistent look:
// logo, cards, section labels, status pills, KPI tiles and buttons.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../theme/app_theme.dart';

/// App logo, read from  assets/images/logo.png.
///
/// TO CHANGE THE LOGO: replace that file with your own PNG (square, ideally
/// 1024×1024, same file name), then do a full restart of the app (not just
/// hot reload). If the file is ever missing, a droplet icon is shown instead.
const String kLogoAsset = 'assets/images/logo.png';

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 96});
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    // Circular frame: white disc (so the logo reads well in dark mode too),
    // a ring in the accent colour, and a soft shadow.
    final ring = (size * 0.03).clamp(1.5, 4.0);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: c.accent.withValues(alpha: .45), width: ring),
        boxShadow: const [
          BoxShadow(color: Color(0x1A000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: ClipOval(
        child: Image.asset(
          kLogoAsset,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) =>
              Icon(Icons.water_drop_rounded, color: c.accent, size: size * 0.5),
        ),
      ),
    );
  }
}

/// White rounded card with a hairline border.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.onTap,
    this.dashed = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;

  /// Transparent "add" style card.
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Material(
      color: dashed ? Colors.transparent : (color ?? c.surface),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                color: color != null ? Colors.transparent : c.line,
                width: dashed ? 1.5 : 1),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Small uppercase heading above a group of content.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Row(children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: .8,
                color: c.muted),
          ),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Square icon container used in list rows.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.accent = true, this.size = 40});
  final IconData icon;
  final bool accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: accent ? c.accentSoft : c.chip,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: size * .5, color: accent ? c.accent : c.text),
    );
  }
}

/// Coloured "● Pending" style pill for a record status.
class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final (label, dot) = switch (status) {
      RecordStatus.synced => ('Synced', AppColors.green),
      RecordStatus.failed => ('Failed', AppColors.red),
      RecordStatus.draft => ('Draft', c.muted),
      _ => ('Pending', AppColors.amber),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label,
            style: TextStyle(
                fontSize: 11.5, fontWeight: FontWeight.w600, color: c.text)),
      ]),
    );
  }
}

/// Big number with a caption (Drafts / To sync / Synced).
class KpiTile extends StatelessWidget {
  const KpiTile(
      {super.key, required this.value, required this.label, this.color});
  final String value;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value,
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                  color: color ?? c.text)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 11.5, color: c.muted)),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ buttons

/// Full-width primary action. [inverse] = black (light) / white (dark)
/// block like the inspiration design; otherwise the accent colour.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.inverse = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool inverse;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final bg = inverse ? c.inverse : c.accent;
    final fg = inverse ? c.onInverse : c.onAccent;
    return FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      child: busy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: fg))
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
              Text(label),
            ]),
    );
  }
}

/// Bordered secondary action.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton(
      {super.key, required this.label, required this.onPressed, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        backgroundColor: c.surface,
        minimumSize: const Size.fromHeight(50),
        side: BorderSide(color: c.line, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

// ------------------------------------------------------------------ helpers

/// Icon for a category's iconKey.
IconData categoryIcon(String key) => switch (key) {
      'drop' => Icons.water_drop_outlined,
      'paw' => Icons.pets_outlined,
      'bug' => Icons.bug_report_outlined,
      'eco' => Icons.eco_outlined,
      'soil' => Icons.grass_outlined,
      _ => Icons.science_outlined,
    };

/// Icons a user can choose for a new category.
const categoryIconChoices = ['science', 'drop', 'paw', 'bug', 'eco', 'soil'];

String two(int n) => n.toString().padLeft(2, '0');

/// 13:09
String fmtTime(DateTime d) => '${two(d.hour)}:${two(d.minute)}';

/// Thu, 3 Dec
String fmtDay(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
      'Sep', 'Oct', 'Nov', 'Dec'];
  return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
}

/// "Today 13:09", "Yesterday 16:10" or "3 Dec 09:12".
String fmtWhen(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today ${fmtTime(d)}';
  if (diff == 1) return 'Yesterday ${fmtTime(d)}';
  return '${fmtDay(d).substring(5)} ${fmtTime(d)}';
}

/// "just now", "12 min ago", "2 h ago"
String fmtAgo(DateTime? d) {
  if (d == null) return 'never';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  if (m < 60 * 24) return '${m ~/ 60} h ago';
  return fmtWhen(d);
}

/// Shows a short floating message at the bottom of the screen.
void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
}
