import 'package:flutter/material.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';
import 'trufibol_status.dart';

class TrufiBolNoticesPanel extends StatelessWidget {
  const TrufiBolNoticesPanel({
    super.key,
    required this.state,
    required this.onRefresh,
    required this.now,
  });
  final TrufiBolLoadState<NoticesResponse> state;
  final VoidCallback? onRefresh;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final notices = state.snapshot?.data.notices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrufiBolStatus(state: state, onRefresh: onRefresh, notices: true),
        if (notices != null && notices.isEmpty) Text(l10n.trufiBolNoNotices),
        if (notices != null)
          for (final notice in notices)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      notice.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      notice.validTo != null && !now.isBefore(notice.validTo!)
                          ? l10n.trufiBolExpired
                          : now.isBefore(notice.validFrom)
                          ? l10n.trufiBolUpcoming
                          : l10n.trufiBolActive,
                    ),
                    if (notice.place != null) Text(notice.place!),
                    if (notice.text != null) Text(notice.text!),
                    Text(notice.authority),
                    Text(
                      l10n.trufiBolValidFrom(
                        trufiBolDate(context, notice.validFrom),
                      ),
                    ),
                    Text(
                      notice.validTo == null
                          ? l10n.trufiBolOpenEnded
                          : l10n.trufiBolValidTo(
                              trufiBolDate(context, notice.validTo!),
                            ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
