import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/toast.dart';

/// Tells the user which extensions updated themselves. Listening also starts
/// [ExtensionsNotifier] at launch, which checks for those updates.
class ExtensionUpdateToast extends ConsumerWidget {
  final Widget child;

  const ExtensionUpdateToast({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(
      ExtensionsNotifier.provider.select((state) => state.lastAutoUpdate),
      (_, update) {
        final updated = update?.updated;
        if (updated == null) return;
        AppToast.showInfo(
          context,
          title: updated.length == 1
              ? 'Updated ${updated.single.name}'
              : 'Updated ${updated.length} extensions',
          description: updated.length == 1
              ? 'Now on v${updated.single.version}.'
              : [
                  for (final (:name, :version) in updated) '$name v$version',
                ].join(', '),
        );
      },
    );
    return child;
  }
}
