import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/theme.dart';

/// The dock has unbounded height and its Scaffold has consumed the IME inset.
/// Use the window metrics once, at the root overlay, instead of sizing the dock.
class FullscreenDraft extends StatefulWidget {
  const FullscreenDraft({super.key, required this.groupId, required this.onDone, required this.child});

  final Object groupId;
  final VoidCallback onDone;
  final Widget child;

  @override
  State<FullscreenDraft> createState() => _FullscreenDraftState();
}

class _FullscreenDraftState extends State<FullscreenDraft> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayLocation: OverlayChildLocation.rootOverlay,
    overlayChildBuilder: _editor,
    child: const SizedBox(width: double.infinity, height: 48),
  );

  Widget _editor(BuildContext context) {
    final l10n = context.l10n;
    return BlockSemantics(
      // Keep keyboard traversal inside the overlay while the chat stays mounted.
      child: FocusScope(
        child: MediaQuery.fromView(
          view: View.of(context),
          child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            body: SafeArea(
              child: TextFieldTapRegion(
                groupId: widget.groupId,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(l10n.commonEdit, style: Theme.of(context).textTheme.titleMedium)),
                              TextButton(onPressed: widget.onDone, child: Text(l10n.commonDone)),
                            ],
                          ),
                          Expanded(child: widget.child),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
