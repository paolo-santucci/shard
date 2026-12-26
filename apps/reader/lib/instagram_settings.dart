// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart';

import 'instagram_controller.dart';
import 'l10n/generated/app_localizations.dart';

/// Connects or disconnects the single Instagram account.
class InstagramSettingsDialog extends StatefulWidget {
  const InstagramSettingsDialog(this.controller, {super.key});
  final InstagramController controller;

  @override
  State<InstagramSettingsDialog> createState() =>
      _InstagramSettingsDialogState();
}

class _InstagramSettingsDialogState extends State<InstagramSettingsDialog> {
  InstagramAccess _access = InstagramAccess.instagram;
  final _token = TextEditingController();
  bool _consent = false;
  CancelToken? _request;
  String? _problem;

  @override
  void dispose() {
    _request?.cancel();
    _token.dispose();
    super.dispose();
  }

  String _explain(AppLocalizations labels, FailureType type) => switch (type) {
    FailureType.sessionExpired => labels.instagramTokenRejected,
    FailureType.accessDenied => labels.instagramPermissionMissing,
    FailureType.resourceNotFound => labels.instagramNoAccount,
    FailureType.rateLimited => labels.refreshRateLimited,
    FailureType.networkUnavailable ||
    FailureType.timeout => labels.instagramUnreachable,
    _ => labels.instagramConnectFailed,
  };

  Future<void> _connect() async {
    final labels = AppLocalizations.of(context)!;
    final cancel = CancelToken();
    setState(() {
      _request = cancel;
      _problem = null;
    });
    String? problem;
    try {
      final accounts = await widget.controller.accounts(
        _access,
        _token.text,
        cancel,
      );
      if (!mounted) return;
      final account = accounts.length == 1
          ? accounts.single
          : await _choose(accounts);
      if (account != null) {
        try {
          await widget.controller.connect(account);
          _token.clear();
        } catch (_) {
          problem = labels.instagramKeyringFailed;
        }
      }
    } on SourceFailure catch (failure) {
      problem = _explain(labels, failure.type);
    } catch (_) {
      problem = labels.instagramConnectFailed;
    }
    if (mounted) {
      setState(() {
        _request = null;
        _problem = problem;
      });
    }
  }

  Future<InstagramSession?> _choose(List<InstagramSession> accounts) =>
      showDialog<InstagramSession>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(AppLocalizations.of(context)!.instagramChooseAccount),
          children: [
            for (final account in accounts)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, account),
                child: Text('@${account.username}'),
              ),
          ],
        ),
      );

  Future<void> _disconnect() async {
    final labels = AppLocalizations.of(context)!;
    String? problem;
    try {
      await widget.controller.disconnect();
    } catch (_) {
      problem = labels.instagramKeyringFailed;
    }
    if (mounted) setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final status = widget.controller.status;
        final busy = _request != null;
        final username = widget.controller.username ?? '';
        return AlertDialog(
          title: Text(labels.instagramSettings),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(switch (status) {
                    InstagramStatus.disconnected =>
                      labels.instagramDisconnected,
                    InstagramStatus.expired => labels.instagramExpired,
                    InstagramStatus.connected =>
                      widget.controller.access == InstagramAccess.facebook
                          ? labels.instagramConnectedDiscovery(username)
                          : labels.instagramConnectedOwn(username),
                  }),
                  if (status != InstagramStatus.connected) ...[
                    const SizedBox(height: 12),
                    Text(labels.instagramRequirements),
                    RadioGroup<InstagramAccess>(
                      groupValue: _access,
                      onChanged: (value) {
                        if (!busy) setState(() => _access = value ?? _access);
                      },
                      child: Column(
                        children: [
                          RadioListTile(
                            value: InstagramAccess.instagram,
                            title: Text(labels.instagramAccessOwn),
                            subtitle: Text(labels.instagramAccessOwnDetail),
                          ),
                          RadioListTile(
                            value: InstagramAccess.facebook,
                            title: Text(labels.instagramAccessDiscovery),
                            subtitle: Text(
                              labels.instagramAccessDiscoveryDetail,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextField(
                      controller: _token,
                      enabled: !busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: labels.instagramToken,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    CheckboxListTile(
                      value: _consent,
                      title: Text(labels.instagramConsent),
                      onChanged: busy
                          ? null
                          : (value) =>
                                setState(() => _consent = value ?? false),
                    ),
                  ],
                  if (busy) const LinearProgressIndicator(),
                  if (_problem != null)
                    Text(
                      _problem!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (status != InstagramStatus.disconnected)
              TextButton(
                onPressed: busy ? null : _disconnect,
                child: Text(labels.instagramDisconnect),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(labels.close),
            ),
            if (status != InstagramStatus.connected)
              FilledButton(
                onPressed: busy || !_consent || _token.text.trim().isEmpty
                    ? null
                    : () => unawaited(_connect()),
                child: Text(labels.instagramConnect),
              ),
          ],
        );
      },
    );
  }
}
