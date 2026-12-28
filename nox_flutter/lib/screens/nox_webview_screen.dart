import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/local_www_server.dart';
import '../services/vpn_probe_service.dart';
import '../services/web_audio_bridge.dart';

class NoxWebViewScreen extends StatefulWidget {
  final LocalWwwServer server;
  final WebAudioBridgeHandler audio;
  final VpnProbeService vpnProbe;

  const NoxWebViewScreen({
    super.key,
    required this.server,
    required this.audio,
    required this.vpnProbe,
  });

  @override
  State<NoxWebViewScreen> createState() => _NoxWebViewScreenState();
}

class _NoxWebViewScreenState extends State<NoxWebViewScreen> with WidgetsBindingObserver {
  late final WebViewController _ctrl;
  bool _pageReady = false;
  NoxNetEnv? _lastEnv;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    widget.audio.onJsEvent = _sendAudioEvent;
    widget.audio.onJsCommand = _runJs;

    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      ..addJavaScriptChannel('NoxBridge', onMessageReceived: _onJsMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            _pageReady = true;
            if (_lastEnv != null) {
              _pushNetEnv(_lastEnv!);
            }
            unawaited(_refreshNetEnv());
            widget.audio.sendSync();
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.server.indexUrl));

    unawaited(_refreshNetEnv());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.audio.onJsEvent = null;
    widget.audio.onJsCommand = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshNetEnv());
      widget.audio.sendSync();
    }
  }

  Future<void> _refreshNetEnv() async {
    final env = await widget.vpnProbe.probe();
    widget.server.useLocalTermux = env.localServer;
    _lastEnv = env;
    if (_pageReady) {
      _pushNetEnv(env);
    }
  }

  void _pushNetEnv(NoxNetEnv env) {
    final map = {
      ...env.toJson(),
      'proxyOrigin': widget.server.originUrl,
    };
    final jsonEnv = jsonEncode(map);
    _runJs('if(window._setNoxNetEnv)window._setNoxNetEnv($jsonEnv);');
  }

  void _sendAudioEvent(Map<String, dynamic> ev) {
    if (!_pageReady) return;
    final payload = jsonEncode(ev);
    _runJs('if(window._onNativeAudio)window._onNativeAudio($payload);');
  }

  void _runJs(String js) {
    if (!_pageReady) return;
    unawaited(_ctrl.runJavaScript(js).catchError((_) {}));
  }

  void _onJsMessage(JavaScriptMessage msg) {
    try {
      final map = jsonDecode(msg.message);
      if (map is! Map<String, dynamic>) return;
      final type = (map['type'] ?? '').toString();
      switch (type) {
        case 'haptic':
          final style = (map['style'] ?? 'light').toString();
          if (style == 'selection') {
            HapticFeedback.selectionClick();
          } else if (style == 'medium' || style == 'heavy') {
            HapticFeedback.mediumImpact();
          } else {
            HapticFeedback.lightImpact();
          }
          break;
        case 'avLoad':
          final url = (map['url'] ?? '').toString();
          if (url.isEmpty) return;
          unawaited(widget.audio.avLoad(
            url: url,
            title: (map['title'] ?? 'Nox').toString(),
            artist: (map['artist'] ?? '').toString(),
            artwork: (map['artwork'] ?? '').toString(),
            duration: (map['duration'] is num) ? (map['duration'] as num).toDouble() : 0.0,
            maxDuration: (map['maxDuration'] is num) ? (map['maxDuration'] as num).toDouble() : 0.0,
            rate: (map['rate'] is num) ? (map['rate'] as num).toDouble() : 1.0,
            autoplay: map['autoplay'] != false,
          ));
          break;
        case 'avPreload':
          final url = (map['url'] ?? '').toString();
          if (url.isNotEmpty) widget.audio.avPreload(url);
          break;
        case 'avUpdateArtwork':
          final art = (map['artwork'] ?? '').toString();
          if (art.isNotEmpty) widget.audio.updateArtwork(art);
          break;
        case 'avPause':
          unawaited(widget.audio.pause());
          break;
        case 'avResume':
          unawaited(widget.audio.play());
          break;
        case 'avSeek':
          final sec = (map['time'] is num) ? (map['time'] as num).toDouble() : 0.0;
          unawaited(widget.audio.seek(Duration(milliseconds: (sec * 1000).round())));
          break;
        case 'avSetRate':
          final r = (map['rate'] is num) ? (map['rate'] as num).toDouble() : 1.0;
          unawaited(widget.audio.setRate(r));
          break;
        case 'avSetVolume':
          final v = (map['volume'] is num) ? (map['volume'] as num).toDouble() : 1.0;
          unawaited(widget.audio.setVolume(v));
          break;
        case 'avSetMaxDuration':
          final md = (map['maxDuration'] is num) ? (map['maxDuration'] as num).toDouble() : 0.0;
          widget.audio.setMaxDuration(md);
          break;
        case 'avSync':
          widget.audio.sendSync();
          break;
        case 'otaApply':
          final html = (map['html'] ?? '').toString();
          if (html.length > 10000) {
            unawaited(() async {
              final ok = await widget.server.saveOtaHtml(html);
              if (ok && mounted) {
                await _ctrl.loadRequest(
                  Uri.parse('${widget.server.indexUrl}?ota=${DateTime.now().millisecondsSinceEpoch}'),
                );
              }
            }());
          }
          break;
        case 'otaConfirmBoot':
          break;
        default:
          break;
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _runJs(
          '(()=>{const o=document.querySelector(".sheet.on");'
          'if(o){const b=o.querySelector("[data-act=closepl],[data-act=closelist],[data-act=close]");'
          'if(b)b.click();else o.classList.remove("on");return;}'
          'const fl=document.querySelector("#nav button[data-tab=flow]");if(fl)fl.click();})();',
        );
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: SafeArea(
          bottom: false,
          child: WebViewWidget(controller: _ctrl),
        ),
      ),
    );
  }
}
