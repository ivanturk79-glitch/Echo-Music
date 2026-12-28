import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';

class SettingsSheet extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;

  const SettingsSheet({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
  });

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late final TextEditingController _accCtrl;
  bool _reconnecting = false;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _accCtrl = TextEditingController(text: widget.storage.accountCode);
  }

  @override
  void dispose() {
    _accCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF16161C),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Widget _accentChip({
    required String label,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.54) : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.58),
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: widget.audio.accentColor,
      builder: (_, accent, __) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF09090C),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(top: BorderSide(color: Color(0x18FFFFFF))),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Настройки',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Таймер сна
                const Text(
                  'Таймер сна',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String?>(
                  valueListenable: widget.audio.sleepLabel,
                  builder: (_, sleepLbl, __) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _accentChip(
                        label: 'Выкл',
                        selected: sleepLbl == null,
                        accent: accent,
                        onTap: () {
                          widget.audio.setSleepTimer();
                          _toast('Таймер сна выключен');
                        },
                      ),
                      _accentChip(
                        label: 'Конец трека',
                        selected: sleepLbl == 'Конец трека',
                        accent: accent,
                        onTap: () {
                          widget.audio.setSleepTimer(endOfTrack: true);
                          _toast('Пауза в конце трека');
                        },
                      ),
                      for (final m in [15, 30, 45, 60])
                        _accentChip(
                          label: '$m мин',
                          selected: sleepLbl == '$m мин',
                          accent: accent,
                          onTap: () {
                            widget.audio.setSleepTimer(duration: Duration(minutes: m));
                            _toast('Таймер сна: $m мин');
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // Скорость воспроизведения
                const Text(
                  'Скорость воспроизведения',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<double>(
                  valueListenable: widget.audio.playbackSpeed,
                  builder: (_, sp, __) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in [0.75, 0.9, 1.0, 1.15, 1.25, 1.5])
                        _accentChip(
                          label: '${v}×',
                          selected: (sp - v).abs() < 0.02,
                          accent: accent,
                          onTap: () {
                            widget.audio.setPlaybackSpeed(v);
                            _toast('Скорость: ${v}×');
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // Тема оформления
                const Text(
                  'Тема оформления',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                AnimatedBuilder(
                  animation: widget.storage,
                  builder: (_, __) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _accentChip(
                        label: 'Под обложку',
                        selected: !widget.storage.oledMode,
                        accent: accent,
                        onTap: () => widget.storage.setOledMode(false),
                      ),
                      _accentChip(
                        label: 'Чистый OLED',
                        selected: widget.storage.oledMode,
                        accent: accent,
                        onTap: () => widget.storage.setOledMode(true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // Аккаунт и облако Nox
                const Text(
                  'Аккаунт и облако Nox',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _accCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 14.5),
                        decoration: InputDecoration(
                          hintText: 'Логин / код аккаунта Nox',
                          hintStyle: const TextStyle(color: Color(0xFF777788)),
                          filled: true,
                          fillColor: const Color(0xFF111114),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: accent.withValues(alpha: 0.55)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: _syncing
                          ? null
                          : () async {
                              HapticFeedback.lightImpact();
                              setState(() => _syncing = true);
                              final msg = await widget.api.syncNoxAccount(
                                _accCtrl.text.trim(),
                                widget.storage,
                              );
                              if (!mounted) return;
                              setState(() => _syncing = false);
                              _toast(msg);
                            },
                      child: Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _syncing ? '...' : 'Синк',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),

                // Сервер и версия
                const Text(
                  'Подключение и приложение',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                AnimatedBuilder(
                  animation: widget.api,
                  builder: (_, __) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D0D10),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: widget.api.isConnected
                                ? const Color(0xFF4ADE80)
                                : const Color(0xFFFF6B6B),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Nox Flutter v2.2',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                widget.api.connectionLabel,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.52),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _accentChip(
                          label: _reconnecting ? '...' : 'Обновить',
                          selected: true,
                          accent: accent,
                          onTap: () async {
                            if (_reconnecting) return;
                            setState(() => _reconnecting = true);
                            await widget.api.detectBestServer();
                            if (mounted) setState(() => _reconnecting = false);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
