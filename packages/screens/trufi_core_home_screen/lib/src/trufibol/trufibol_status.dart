import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';

String trufiBolDate(BuildContext context, DateTime date) => DateFormat.yMd(
  Localizations.localeOf(context).toLanguageTag(),
).add_Hm().format(date.toUtc().subtract(const Duration(hours: 4)));

class TrufiBolStatus<T> extends StatelessWidget {
  const TrufiBolStatus({
    super.key,
    required this.state,
    required this.onRefresh,
    this.fetchedAt,
    this.stale,
    this.notices = false,
    this.showRefresh = true,
  });
  final TrufiBolLoadState<T> state;
  final VoidCallback? onRefresh;
  final DateTime? fetchedAt;
  final bool? stale;
  final bool notices;
  final bool showRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final error = state.error;
    final date = fetchedAt ?? state.snapshot?.fetchedAt;
    final message = switch (error?.kind) {
      null => null,
      TrufiBolErrorKind.unauthorized => l10n.trufiBolUnauthorized,
      TrufiBolErrorKind.rateLimited => l10n.trufiBolRateLimited,
      TrufiBolErrorKind.notFound => l10n.trufiBolNotFound,
      _ => notices ? l10n.trufiBolNoticesError : l10n.trufiBolError,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notices || showRefresh)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (notices && date != null)
                      Text(
                        l10n.trufiBolUpdated(trufiBolDate(context, date)),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (notices &&
                        ((stale ?? state.stale) ||
                            (state.error != null && date != null)))
                      Text(
                        notices
                            ? l10n.trufiBolNoticesStale
                            : l10n.trufiBolStale,
                      ),
                  ],
                ),
              ),
              if (showRefresh)
                IconButton(
                  tooltip: l10n.trufiBolRefresh,
                  onPressed: state.loading || state.authorizationRequired
                      ? null
                      : onRefresh,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
        if (state.loading && date == null)
          LinearProgressIndicator(
            semanticsLabel: notices
                ? l10n.trufiBolNoticesLoading
                : l10n.trufiBolLoading,
          ),
        if (!notices && (stale ?? state.stale) && message == null)
          Text(state.loading ? l10n.trufiBolLoading : l10n.trufiBolUnavailable),
        if (message != null) Semantics(liveRegion: true, child: Text(message)),
      ],
    );
  }
}
