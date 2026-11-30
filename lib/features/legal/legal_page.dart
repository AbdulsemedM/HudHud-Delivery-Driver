import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/config/app_config.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Which hosted legal page to show.
enum LegalDocumentType {
  terms('driver-terms', 'legal.terms'),
  privacy('driver-privacy', 'legal.privacy');

  const LegalDocumentType(this.slug, this.titleKey);

  /// Path segment under `/legal/` on the API host.
  final String slug;
  final String titleKey;

  /// Hosted on the same server as this build's API. The pages are Blade views
  /// in hudhud-delivery-api (`resources/views/legal/`), so the text changes on
  /// an API deploy with no app release. `?app=1` hides the site header.
  Uri get uri => Uri.parse('${AppConfig.originUrl}/legal/$slug?app=1');
}

/// Driver & Partner Terms or Privacy Policy, loaded in a WebView.
///
/// Reachable from the login and sign-up screens, so it must not need a
/// signed-in session.
class LegalPage extends StatefulWidget {
  const LegalPage({super.key, required this.type});

  final LegalDocumentType type;

  static Future<void> open(BuildContext context, LegalDocumentType type) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LegalPage(type: type)),
    );
  }

  @override
  State<LegalPage> createState() => _LegalPageState();
}

class _LegalPageState extends State<LegalPage> {
  late final Uri _uri = widget.type.uri;
  late final WebViewController _controller;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      // Static pages: nothing on them needs script.
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false) return;
            _fail();
          },
          onHttpError: (error) {
            if ((error.response?.statusCode ?? 0) >= 400) _fail();
          },
        ),
      );
    _load();
  }

  void _fail() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  void _load() {
    setState(() {
      _failed = false;
      _loading = true;
    });
    _controller.loadRequest(_uri);
  }

  /// Keep the other legal pages in the WebView; send mailto:, tel: and any
  /// other site to the system so the WebView never becomes a browser.
  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final target = Uri.tryParse(request.url);
    if (target == null) return NavigationDecision.prevent;
    if (target.host == _uri.host && target.pathSegments.contains('legal')) {
      return NavigationDecision.navigate;
    }
    launchUrl(target, mode: LaunchMode.externalApplication);
    return NavigationDecision.prevent;
  }

  @override
  Widget build(BuildContext context) {
    _controller.setBackgroundColor(Theme.of(context).scaffoldBackgroundColor);
    return Scaffold(
      appBar: AppBar(title: Text(widget.type.titleKey.tr())),
      body: Stack(
        children: [
          if (!_failed) WebViewWidget(controller: _controller),
          if (_failed)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_off_rounded,
                        size: 48, color: Colors.grey.shade500),
                    const SizedBox(height: 16),
                    Text(
                      'legal.load_failed'.tr(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, height: 1.5),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _load,
                      child: Text('legal.retry'.tr()),
                    ),
                    TextButton(
                      onPressed: () =>
                          launchUrl(_uri, mode: LaunchMode.externalApplication),
                      child: Text('legal.open_in_browser'.tr()),
                    ),
                  ],
                ),
              ),
            ),
          if (_loading && !_failed)
            const Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}

/// Terms and Privacy rows for the profile (settings) pages.
class LegalLinksCard extends StatelessWidget {
  const LegalLinksCard({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, LegalDocumentType type) => ListTile(
          leading: Icon(icon, color: Colors.deepOrange.shade700),
          title: Text(type.titleKey.tr()),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => LegalPage.open(context, type),
        );

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tile(Icons.description_outlined, LegalDocumentType.terms),
          const Divider(height: 1),
          tile(Icons.privacy_tip_outlined, LegalDocumentType.privacy),
        ],
      ),
    );
  }
}

/// "By continuing, you agree to HudHud's Terms & Conditions and Privacy
/// Policy", both tappable. Shown on the login screen.
class LegalConsentNotice extends StatefulWidget {
  const LegalConsentNotice({super.key, this.color, this.linkColor});

  final Color? color;
  final Color? linkColor;

  @override
  State<LegalConsentNotice> createState() => _LegalConsentNoticeState();
}

class _LegalConsentNoticeState extends State<LegalConsentNotice> {
  late final TapGestureRecognizer _terms = TapGestureRecognizer()
    ..onTap = () => LegalPage.open(context, LegalDocumentType.terms);
  late final TapGestureRecognizer _privacy = TapGestureRecognizer()
    ..onTap = () => LegalPage.open(context, LegalDocumentType.privacy);

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final linkColor = widget.linkColor ?? Theme.of(context).colorScheme.primary;
    final link = TextStyle(
      color: linkColor,
      fontWeight: FontWeight.w700,
      decoration: TextDecoration.underline,
      decorationColor: linkColor,
    );
    return Text.rich(
      TextSpan(
        style: TextStyle(
          fontSize: 13,
          height: 1.5,
          color: widget.color ?? Colors.grey.shade600,
        ),
        children: [
          TextSpan(text: 'legal.consent_prefix'.tr()),
          TextSpan(
            text: LegalDocumentType.terms.titleKey.tr(),
            style: link,
            recognizer: _terms,
          ),
          TextSpan(text: 'legal.consent_and'.tr()),
          TextSpan(
            text: LegalDocumentType.privacy.titleKey.tr(),
            style: link,
            recognizer: _privacy,
          ),
          TextSpan(text: 'legal.consent_suffix'.tr()),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
