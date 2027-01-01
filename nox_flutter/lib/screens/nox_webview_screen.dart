import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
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
  static const int nativeBuild = 395;

  late final WebViewController _ctrl;
  bool _pageReady = false;
  bool _loadFailed = false;
  NoxNetEnv? _lastEnv;
  Timer? _otaBootWatchdog;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  int _lastGyroMs = 0;
  double _lastGyroDeg = 0.0;
  int _lastShakeMs = 0;
  bool _appActive = true;
  bool _festiveEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    widget.audio.onJsEvent = _sendAudioEvent;
    widget.audio.onJsCommand = _runJs;
    widget.server.onOtaPendingSaved = _startOtaBootWatchdog;

    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      ..addJavaScriptChannel('NoxBridge', onMessageReceived: _onJsMessage)
      ..setOnJavaScriptAlertDialog(_onJsAlert)
      ..setOnJavaScriptConfirmDialog(_onJsConfirm)
      ..setOnJavaScriptTextInputDialog(_onJsPrompt)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _pageReady = false;
            if (_loadFailed && mounted) {
              setState(() => _loadFailed = false);
            }
          },
          onPageFinished: (_) {
            _pageReady = true;
            if (_loadFailed && mounted) {
              setState(() => _loadFailed = false);
            }
            if (_lastEnv != null) {
              _pushNetEnv(_lastEnv!);
            }
            unawaited(_refreshNetEnv());
            widget.audio.sendSync();
          },
          onWebResourceError: (err) {
            if (err.isForMainFrame == true) {
              unawaited(_handleMainFrameError());
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.server.indexUrl));

    unawaited(_armOtaWatchdogIfPending());
    unawaited(_refreshNetEnv());
    _startTiltStream();
  }

  Future<void> _onJsAlert(JavaScriptAlertDialogRequest req) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        content: Text(req.message, style: const TextStyle(color: Colors.white)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<bool> _onJsConfirm(JavaScriptConfirmDialogRequest req) async {
    if (!mounted) return false;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        content: Text(req.message, style: const TextStyle(color: Colors.white)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('OK', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  Future<String> _onJsPrompt(JavaScriptTextInputDialogRequest req) async {
    if (!mounted) return '';
    final tc = TextEditingController(text: req.defaultText ?? '');
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(req.message, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 12),
            TextField(
              controller: tc,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white38)),
                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(''),
            child: const Text('Отмена', style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(tc.text),
            child: const Text('OK', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    tc.dispose();
    return res ?? '';
  }

  void _startTiltStream() {
    try {
      _accelSub = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen(
        (ev) {
          if (!_pageReady || !_appActive) return;
          final now = DateTime.now().millisecondsSinceEpoch;
          final mag = math.sqrt(ev.x * ev.x + ev.y * ev.y + ev.z * ev.z);
          if (mag > 26.0 && now - _lastShakeMs > 1600) {
            _lastShakeMs = now;
            _runJs('if(window._onNativeShake)window._onNativeShake();');
          }
          if (!_festiveEnabled) return;
          final minIntervalMs = Platform.isAndroid ? 80 : 32;
          if (now - _lastGyroMs < minIntervalMs) return;
          final denom = math.sqrt(ev.y * ev.y + ev.z * ev.z);
          final deg = (math.atan2(-ev.x, denom < 0.01 ? 0.01 : denom) * 180.0 / math.pi).clamp(-36.0, 36.0);
          if (Platform.isAndroid && (deg - _lastGyroDeg).abs() < 1.2) return;
          _lastGyroMs = now;
          _lastGyroDeg = deg;
          _runJs('if(window._noxGyro)window._noxGyro(${deg.toStringAsFixed(1)});');
        },
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (_) {}
  }

  Future<void> _armOtaWatchdogIfPending() async {
    if (await widget.server.hasPendingOta()) {
      _startOtaBootWatchdog();
    }
  }

  void _startOtaBootWatchdog() {
    _otaBootWatchdog?.cancel();
    _otaBootWatchdog = Timer(const Duration(seconds: 8), () async {
      await widget.server.rollbackOta();
      if (mounted) {
        await _ctrl.loadRequest(
          Uri.parse('${widget.server.indexUrl}?rollback=${DateTime.now().millisecondsSinceEpoch}'),
        );
      }
    });
  }

  Future<void> _handleMainFrameError() async {
    if (await widget.server.hasPendingOta()) {
      _otaBootWatchdog?.cancel();
      await widget.server.rollbackOta();
      if (mounted) {
        await _ctrl.loadRequest(
          Uri.parse('${widget.server.indexUrl}?rollback=${DateTime.now().millisecondsSinceEpoch}'),
        );
      }
      return;
    }
    if (mounted) {
      setState(() => _loadFailed = true);
    }
  }

  @override
  void dispose() {
    _otaBootWatchdog?.cancel();
    _accelSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.server.onOtaPendingSaved = null;
    widget.audio.onJsEvent = null;
    widget.audio.onJsCommand = null;
    widget.vpnProbe.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = (state == AppLifecycleState.resumed);
    widget.audio.isInBackground = !_appActive;
    if (_appActive) {
      if (_accelSub?.isPaused == true) {
        _accelSub?.resume();
      }
      unawaited(() async {
        await widget.server.ensureRunning();
        await _refreshNetEnv();
        widget.audio.sendSync();
      }());
    } else {
      if (_accelSub?.isPaused == false) {
        _accelSub?.pause();
      }
    }
  }

  Future<void> _refreshNetEnv() async {
    final fullFut = widget.vpnProbe.probe();
    // Немедленно выставляем vpnOn (~120–250мс), не дожидаясь 1.8с замера RU-туннелей!
    unawaited(widget.vpnProbe.probeVpnFast().then((fastVpn) {
      if (widget.server.vpnOn != fastVpn) {
        widget.server.vpnOn = fastVpn;
        if (_pageReady) {
          _pushNetEnv(NoxNetEnv(
            localServer: widget.server.useLocalTermux,
            vpnOn: fastVpn,
            bestTunnelBase: widget.server.bestTunnelBase,
          ));
        }
      }
    }).catchError((_) {}));
    final env = await fullFut;
    widget.server.useLocalTermux = env.localServer;
    widget.server.vpnOn = env.vpnOn;
    widget.server.bestTunnelBase = env.bestTunnelBase;
    _lastEnv = env;
    if (_pageReady) {
      _pushNetEnv(env);
    }
  }

  void _pushNetEnv(NoxNetEnv env) {
    final map = {
      ...env.toJson(),
      'proxyOrigin': widget.server.originUrl,
      'localToken': widget.server.localToken,
      'nativeBuild': nativeBuild,
    };
    final jsonEnv = jsonEncode(map);
    _runJs('if(window._setNoxNetEnv)window._setNoxNetEnv($jsonEnv);');
  }

  void _sendAudioEvent(Map<String, dynamic> ev) {
    if (!_pageReady) return;
    if (!_appActive && ev['event'] == 'time') return;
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
            reqId: (map['reqId'] is num) ? (map['reqId'] as num).toInt() : 0,
            trackKey: (map['trackKey'] ?? '').toString(),
          ));
          break;
        case 'avCrossfade':
          final url = (map['url'] ?? '').toString();
          if (url.isEmpty) return;
          unawaited(widget.audio.avCrossfade(
            url: url,
            title: (map['title'] ?? 'Nox').toString(),
            artist: (map['artist'] ?? '').toString(),
            artwork: (map['artwork'] ?? '').toString(),
            duration: (map['duration'] is num) ? (map['duration'] as num).toDouble() : 0.0,
            maxDuration: (map['maxDuration'] is num) ? (map['maxDuration'] as num).toDouble() : 0.0,
            rate: (map['rate'] is num) ? (map['rate'] as num).toDouble() : 1.0,
            fadeSec: (map['fadeSec'] is num) ? (map['fadeSec'] as num).toDouble() : 2.0,
            reqId: (map['reqId'] is num) ? (map['reqId'] as num).toInt() : 0,
            trackKey: (map['trackKey'] ?? '').toString(),
          ));
          break;
        case 'avPreload':
          final url = (map['url'] ?? '').toString();
          if (url.isNotEmpty) {
            widget.audio.avPreload(
              url,
              title: (map['title'] ?? '').toString(),
              artist: (map['artist'] ?? '').toString(),
              artwork: (map['artwork'] ?? '').toString(),
              duration: (map['duration'] is num) ? (map['duration'] as num).toDouble() : 0.0,
              trackKey: (map['trackKey'] ?? '').toString(),
            );
          }
          break;
        case 'avSetMode':
          widget.audio.setMode(
            mode: map['mode']?.toString(),
            sleepEndOfTrack: map['sleepEndOfTrack'] is bool ? map['sleepEndOfTrack'] as bool : null,
          );
          break;
        case 'avAckSkip':
          widget.audio.ackSkip();
          break;
        case 'festiveState':
          _festiveEnabled = map['enabled'] != false;
          break;
        case 'avUpdateArtwork':
          final art = (map['artwork'] ?? '').toString();
          if (art.isNotEmpty) widget.audio.updateArtwork(art);
          break;
        case 'nowPlaying':
          widget.audio.updateNowPlaying(
            title: (map['title'] ?? '').toString(),
            artist: (map['artist'] ?? '').toString(),
            artwork: (map['artwork'] ?? '').toString(),
            duration: (map['duration'] is num) ? (map['duration'] as num).toDouble() : 0.0,
          );
          break;
        case 'avSetQueue':
          final rawItems = map['items'];
          if (rawItems is List) {
            final parsed = rawItems
                .whereType<Map>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList(growable: false);
            widget.audio.setNativeQueue(parsed);
          }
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
        case 'castPicker':
          final hint = Platform.isIOS
              ? 'Откройте Пункт управления → AirPlay для выбора ТВ или колонки'
              : 'Используйте системную «Трансляцию экрана» или подключите Bluetooth-колонку';
          _runJs('if(typeof toast==="function")toast(${jsonEncode(hint)});');
          break;
        case 'airplay':
          final hint = Platform.isIOS
              ? 'Смахните сверху справа (Пункт управления) и выберите значок AirPlay'
              : 'На Android вывод звука настраивается в шторке уведомлений → «Вывод медиа»';
          _runJs('if(typeof toast==="function")toast(${jsonEncode(hint)});');
          break;
        case 'popExit':
          SystemNavigator.pop();
          break;
        case 'otaApply':
          final html = (map['html'] ?? '').toString();
          if (html.length > 10000) {
            unawaited(() async {
              final ok = await widget.server.savePendingOtaHtml(html);
              if (ok && mounted) {
                _startOtaBootWatchdog();
                await _ctrl.loadRequest(
                  Uri.parse('${widget.server.indexUrl}?ota=${DateTime.now().millisecondsSinceEpoch}'),
                );
              }
            }());
          }
          break;
        case 'otaConfirmBoot':
          _otaBootWatchdog?.cancel();
          unawaited(widget.server.confirmOtaBoot());
          break;
        default:
          break;
      }
    } catch (_) {}
  }

  Widget _buildWebView() {
    if (Platform.isAndroid && _ctrl.platform is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: _ctrl.platform,
          displayWithHybridComposition: true,
        ),
      );
    }
    return WebViewWidget(controller: _ctrl);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (!_pageReady || _loadFailed) {
          SystemNavigator.pop();
          return;
        }
        _runJs(
          '(()=>{const tv=document.getElementById("tvView");if(tv&&tv.classList.contains("on")){const b=tv.querySelector("[data-act=exittv]");if(b)b.click();return;}'
          'const ob=document.getElementById("onboard");if(ob&&ob.classList.contains("on")){const b=ob.querySelector("[data-act=skiponb]");if(b)b.click();return;}'
          'const o=document.querySelector(".sheet.on");'
          'if(o){const b=o.querySelector("[data-act=closepl],[data-act=closelist],[data-act=close]");'
          'if(b)b.click();else o.classList.remove("on");return;}'
          'if(document.body.dataset.s&&document.body.dataset.s!=="flow"){'
          'const fl=document.querySelector("#nav button[data-tab=flow]");if(fl){fl.click();return;}}'
          'if(window.NoxBridge)window.NoxBridge.postMessage(JSON.stringify({type:"popExit"}));})();',
        );
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: SafeArea(
          bottom: Platform.isAndroid,
          child: Stack(
            children: [
              _buildWebView(),
              if (_loadFailed)
                Container(
                  color: const Color(0xFF000000),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Не удалось загрузить Nox',
                        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          setState(() => _loadFailed = false);
                          _ctrl.loadRequest(Uri.parse(widget.server.indexUrl));
                        },
                        child: const Text('Повторить'),
                      ),
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: () async {
                          await widget.server.rollbackOta(clearConfirmed: true);
                          if (mounted) {
                            setState(() => _loadFailed = false);
                            await _ctrl.loadRequest(Uri.parse(widget.server.indexUrl));
                          }
                        },
                        child: const Text('Сбросить OTA-обновление', style: TextStyle(color: Colors.white70)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
