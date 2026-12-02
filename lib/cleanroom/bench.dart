import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:openstrap_protocol/openstrap_protocol.dart' show EventId;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/android_native_name.dart';
import '../ble/ble_engine.dart';
import '../ble/ble_state.dart' show LiveStreamOwners;
import '../ecg/ble_ecg_transport.dart';
import '../ecg/ecg_controller.dart';
import '../ecg/ecg_guard_store.dart';
import '../ecg/ecg_models.dart' show EcgWrist;
import '../ecg/ecg_recovery.dart';
import '../gestures/double_tap_repeat.dart';
import '../gestures/gesture_slots.dart';
import '../gestures/imu_readiness.dart';
import '../gestures/strap_event.dart';
import '../gps/screen_wake.dart';
import '../haptics/ble_haptics_port.dart';
import '../haptics/haptic_profile.dart';
import '../haptics/haptics_service.dart';
import '../l10n/app_localizations.dart';
import '../notify/buzz_sequence.dart' show BuzzDelivery;
import '../state/imu_packet.dart';
import '../ui2/charts.dart';
import '../ui2/ecg_widgets.dart' show EcgLivePreview;
import '../ui2/grammar.dart' show Surface;
import '../ui2/profile/firmware_flash_screen.dart';
import '../ui2/profile/tap_take_pad.dart';
import '../ui2/theme.dart';
import '../util/log_file.dart';
import 'band_admission.dart';
import 'session_report.dart';

class CleanroomApp extends StatelessWidget {
  const CleanroomApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Edge Cleanroom',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const _Bench(),
  );
}

class _Candidate {
  _Candidate(this.device);
  final BluetoothDevice device;
  final names = <String>{};
  String get id => device.remoteId.str;
  String get name => names.firstWhere(
    (name) => name.trim().isNotEmpty,
    orElse: () => 'Unknown name',
  );
}

class _Bench extends StatefulWidget {
  const _Bench();

  @override
  State<_Bench> createState() => _BenchState();
}

enum _Tab {
  home('Home', Icons.home_outlined),
  health('Health', Icons.favorite_border),
  raw('Raw signals', Icons.monitor_heart_outlined),
  settings('Settings', Icons.settings_outlined);

  const _Tab(this.label, this.icon);
  final String label;
  final IconData icon;
}

// Owns one approved connection and the foreground tools using it.
class _BenchState extends State<_Bench> with WidgetsBindingObserver {
  static const _keywordsKey = 'cleanroom.blockedKeywords';
  final _prefs = SharedPreferencesAsync();
  final _keywords = TextEditingController(
    text: BandAdmission.defaultBlockedKeywords.join('\n'),
  );
  final _linkChanges = ValueNotifier(0);
  final _candidates = <String, _Candidate>{};
  final _log = ListQueue<String>();
  BandAdmission _admission = BandAdmission(
    BandAdmission.defaultBlockedKeywords,
  );
  _Candidate? _target;
  String? _status;
  bool _busy = false;
  bool _loaded = false;

  _Tab _tab = _Tab.home;
  CleanroomSessionReport? _report;
  Timer? _refresh;
  bool _heartRateOn = false;
  bool _gyroOn = false;
  bool _gesturesOn = false;
  bool _pickingFirmware = false;
  DateTime? _heartRateStarted;
  int? _lastHeartRateTimestamp;
  ImuVector? _gyro;
  DateTime? _gyroAt;
  String? _gesture;
  String? _phraseId;
  EcgWrist _wrist = EcgWrist.left;
  final _ecgGuard = PrefsEcgGuardStore();
  EcgController? _ecg;
  late final BleEngineEcgTransport _ecgTransport = BleEngineEcgTransport(
    engine: _engine,
    serialOf: () => _engine.state.serial,
    onRequestSync: () async {},
  );
  ImuPacketAdapter _imu = ImuPacketAdapter();
  late final _hapticPort = BleEngineHapticsPort(() => _engine);
  late final _haptics = HapticsService(
    port: _hapticPort,
    allowLong: () => false,
    log: _addLog,
  );
  late final _tapRepeat = DoubleTapRepeatSession(
    maxTaps: () => 5,
    window: () => const Duration(seconds: 2),
    onFinished: (count) {
      if (!mounted || !_gesturesOn || !_connected) return;
      _report?.gestures++;
      setState(
        () => _gesture = GestureSlots.nameOf(GestureSlots.ofTaps(count)),
      );
    },
  );

  late final BleEngine _engine = BleEngine(
    diagnosticsOnly: true,
    admitDevice: (device) => _admission.allows(device.remoteId.str, [
      ...?_target?.names,
      device.platformName,
      device.advName,
    ]),
    onNativeName: (device, name) {
      final target = _target;
      if (target != null &&
          target.id == device.remoteId.str &&
          name.trim().isNotEmpty) {
        target.names.add(name);
      }
    },
    onRecord: (_, _) async {},
    onState: (_) => _onBandState(),
    onEvent: _onEvent,
    onLiveFrame: _onLiveFrame,
    onEcgEvent: (event) => _ecgTransport.onEngineEvent(event),
    onReadyEcgRecovery: (engine) async {
      await ecgRecoverRetainedGuard(
        guard: _ecgGuard,
        serial: engine.state.serial,
        cleanup: _ecgTransport.recoveryCleanup,
        log: _addLog,
      );
    },
    liveOwners: () =>
        LiveStreamOwners(visibleLiveHrView: _heartRateOn, imuLab: _gyroOn),
    log: _addLog,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadKeywords());
  }

  bool get _connected =>
      _engine.isConnected && _target != null && !_blocked(_target!);

  void _addLog(String line) {
    if (_log.length == 1000) _log.removeFirst();
    _log.addLast('${DateTime.now().toIso8601String()} $line');
  }

  void _onBandState() {
    if (!mounted) return;
    final state = _engine.state;
    if (state.strapName case final name?) _target?.names.add(name);
    if (_disconnecting != null) {
      _linkChanges.value++;
      return;
    }
    if (_connected) {
      final target = _target!;
      final report = _report ??= CleanroomSessionReport(
        target.name,
        target.id,
        DateTime.now(),
      );
      report.firmware = state.firmware ?? report.firmware;
      report.serial = state.serial ?? report.serial;
      final timestamp = state.liveHrAt;
      final bpm = _liveHeartRate;
      if (timestamp != null &&
          timestamp != _lastHeartRateTimestamp &&
          bpm != null) {
        _lastHeartRateTimestamp = timestamp;
        report.recordHeartRate(bpm);
      }
      _refresh ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        _ecg?.preview.tick();
        setState(() {});
      });
    } else if (_report case final report? when report.endedAt == null) {
      report.endedAt = DateTime.now();
      _resetSignals();
      _admission.clearApproval();
      _target = null;
    }
    _linkChanges.value++;
    setState(() {});
  }

  int? get _liveHeartRate {
    if (!_heartRateOn || !_connected) return null;
    final timestamp = _engine.state.liveHrAt;
    if (timestamp == null ||
        timestamp < (_heartRateStarted?.millisecondsSinceEpoch ?? 0) ||
        DateTime.now().millisecondsSinceEpoch - timestamp > 6000) {
      return null;
    }
    final bpm = _engine.state.liveHr;
    return bpm != null && bpm > 0 ? bpm : null;
  }

  void _onLiveFrame(int packetType, String hex, int? recTs) {
    if (!_gyroOn || !_connected) return;
    final packet = _imu.decode(
      packetType: packetType,
      hex: hex,
      deviceId: _target!.id,
      connectionGeneration: _engine.linkGeneration,
    );
    if (packet == null) return;
    for (final sample in packet.gyroSamples) {
      if (!isValidGyroSample(sample)) continue;
      _gyro = sample;
      _gyroAt = packet.receivedAt;
      _report?.gyroSamples++;
    }
  }

  void _onEvent(StrapEvent event) {
    _haptics.onBandEvent(event);
    if (!_gesturesOn ||
        !_connected ||
        event.eventId != EventId.doubleTap ||
        !event.isLive) {
      return;
    }
    if (!_tapRepeat.open || _tapRepeat.offer(event) == RepeatOffer.newGroup) {
      unawaited(_tapRepeat.begin(event));
    }
  }

  void _resetSignals() {
    _refresh?.cancel();
    _refresh = null;
    _heartRateOn = false;
    _gyroOn = false;
    _gyro = null;
    _gyroAt = null;
    _gesturesOn = false;
    _gesture = null;
    _tapRepeat.dispose();
  }

  Future<void> _toggleHeartRate() => _run(() async {
    if (!_connected) return;
    _heartRateOn = !_heartRateOn;
    _heartRateStarted = _heartRateOn ? DateTime.now() : null;
    await _engine.reconcileLiveStreams();
  });

  Future<void> _toggleGyro() => _run(() async {
    if (!_connected) return;
    _gyroOn = !_gyroOn;
    _gyro = null;
    _gyroAt = null;
    if (_gyroOn) {
      await _engine.clearRadioFallbackAndReconcile();
    } else {
      await _engine.reconcileLiveStreams();
    }
  });

  EcgController _makeEcg() => EcgController(
    transport: _ecgTransport,
    guard: _ecgGuard,
    save: (_, _) async {},
    busyReason: () => _haptics.playing ? 'haptics' : null,
    holdScreen: ScreenWake.hold,
    releaseScreen: ScreenWake.releaseOwner,
    log: _addLog,
  )..addListener(_onEcgChanged);

  void _onEcgChanged() {
    if (!mounted) return;
    _report?.ecgStatus = _ecgLabel;
    setState(() {});
  }

  String get _ecgLabel => switch (_ecg?.state.phase) {
    null || EcgCapturePhase.idle => 'Off',
    EcgCapturePhase.recovering => 'Recovering',
    EcgCapturePhase.preparing || EcgCapturePhase.starting => 'Enabling',
    EcgCapturePhase.waiting => 'Waiting for contact',
    EcgCapturePhase.active => 'Reading ${_ecg!.state.progress}%',
    EcgCapturePhase.contactLost => 'Contact lost',
    EcgCapturePhase.restarting => 'Restarting',
    EcgCapturePhase.saving || EcgCapturePhase.cleaningUp => 'Finishing',
    EcgCapturePhase.completed => 'Finished',
    EcgCapturePhase.cancelled =>
      _ecg!.state.reason == 'gesture' ? 'Finished' : 'Stopped',
    EcgCapturePhase.disconnected => 'Disconnected',
    EcgCapturePhase.incompatible => 'Unsupported band',
    EcgCapturePhase.busy => 'Band busy',
    EcgCapturePhase.failed => 'Capture failed',
    EcgCapturePhase.unreadable => 'Unreadable',
    EcgCapturePhase.inconclusiveRetry => 'Inconclusive',
  };

  Future<void> _toggleEcg() => _run(() async {
    if (!_connected || !_engine.isMaverick) return;
    final controller = _ecg ??= _makeEcg();
    if (controller.isCapturing) {
      await controller.cancel();
    } else {
      await controller.begin(_wrist, persist: false);
    }
  });

  Future<void> _playPhrase(HapticPhrase phrase) => _run(() async {
    final profile = _haptics.profile;
    if (!_connected || profile == null) return;
    final generation = _engine.linkGeneration;
    final result = await _haptics.asWanted(
      () =>
          _disconnecting == null &&
          _connected &&
          _engine.linkGeneration == generation,
      () => _haptics.runJob(1, (job) async {
        final sent = await job.write(
          () => _hapticPort.buzzMaverickPattern(phrase.effects, phrase.loop),
        );
        return sent ? BuzzDelivery.complete : BuzzDelivery.rejected;
      }, settle: Duration(milliseconds: phrase.unitsMax * profile.unitMs)),
    );
    if (result != BuzzDelivery.complete) {
      _status = 'Haptic playback: ${result.name}.';
    }
  });

  Future<void> _tapRhythm() => _run(() async {
    final generation = _engine.linkGeneration;
    final rhythm = await showTapTakePad(
      context,
      padKey: const Key('cleanroom-haptics-pad'),
    );
    if (!mounted ||
        rhythm == null ||
        !_connected ||
        _engine.linkGeneration != generation) {
      return;
    }
    final result = await _haptics.asWanted(
      () =>
          _disconnecting == null &&
          _connected &&
          _engine.linkGeneration == generation,
      () => _haptics.deliver(rhythm),
    );
    if (result != BuzzDelivery.complete) {
      _status = 'Haptic playback: ${result.name}.';
    }
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Picking a firmware file opens an Android activity. The already
    // approved link stays pinned while that picker is open.
    if (state == AppLifecycleState.detached ||
        (state == AppLifecycleState.paused && !_pickingFirmware)) {
      unawaited(_disconnect().catchError((Object e) => _addLog('$e')));
    }
  }

  Future<void> _loadKeywords() async {
    await _run(() async {
      final saved = await _prefs.getStringList(_keywordsKey);
      if (!mounted) return;
      if (saved != null) {
        _admission = BandAdmission(saved);
        _keywords.text = _admission.blockedKeywords.join('\n');
      }
      _loaded = true;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) _status = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void>? _disconnecting;

  Future<void> _disconnect() =>
      _disconnecting ??= _closeBand().whenComplete(() => _disconnecting = null);

  Future<void> _closeBand() async {
    _resetSignals();
    try {
      await _ecg?.cancel();
      await _engine.reconcileLiveStreams();
    } finally {
      final report = _report;
      if (report != null) report.endedAt ??= DateTime.now();
      _admission.clearApproval();
      _target = null;
      _candidates.clear();
      await _engine.disconnect();
      _resetSignals();
      if (mounted) setState(() {});
    }
  }

  Future<void> _saveKeywords() => _run(() async {
    await _disconnect();
    final policy = BandAdmission(_keywords.text.split('\n'));
    await _prefs.setStringList(_keywordsKey, policy.blockedKeywords.toList());
    _admission = policy;
    if (mounted) _keywords.text = policy.blockedKeywords.join('\n');
  });

  Future<void> _scan() => _run(() async {
    await _disconnect();
    Object? scanError;
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final result in results) {
        final advertisement = result.advertisementData;
        final names = [advertisement.advName, result.device.platformName];
        final id = result.device.remoteId.str;
        final candidate = _candidates.putIfAbsent(
          id,
          () => _Candidate(result.device),
        );
        candidate.names.addAll(names.where((name) => name.trim().isNotEmpty));
      }
    }, onError: (Object error) => scanError = error);
    try {
      await FlutterBluePlus.startScan(
        withServices: whoopScanServiceUuids(),
        timeout: const Duration(seconds: 6),
        continuousUpdates: true,
      );
      await FlutterBluePlus.isScanning.where((scanning) => !scanning).first;
      if (scanError case final error?) throw error;
      if (_candidates.isEmpty) _status = 'No bands found.';
    } catch (_) {
      _candidates.clear();
      rethrow;
    } finally {
      await sub.cancel();
    }
  });

  Future<void> _connect(_Candidate candidate) => _run(() async {
    final nativeName = Platform.isAndroid
        ? await AndroidNativeName.of(candidate.id)
        : null;
    if (!mounted) return;
    if (nativeName != null && nativeName.trim().isNotEmpty) {
      candidate.names.add(nativeName);
    }
    if (_blocked(candidate)) {
      _status = 'This band is blocked or has no usable name.';
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connect to this test band?'),
        content: Text(
          '${candidate.name}\n${candidate.id}\n\n'
          'Check this Bluetooth ID against the band you intend to test.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!_admission.approve(candidate.id, _currentNames(candidate))) {
      _status = 'This band is blocked or has no usable name.';
      return;
    }
    _target = candidate;
    _report = null;
    _lastHeartRateTimestamp = null;
    _phraseId = null;
    _imu = ImuPacketAdapter();
    _ecg?.dispose();
    _ecg = null;
    _candidates.clear();
    final connected = await _engine.connect(candidate.device);
    if (_blocked(candidate)) {
      await _disconnect();
      _status = 'The band reported a blocked name. Disconnected.';
    } else if (!connected) {
      await _disconnect();
      _status = 'Connection failed. Save the log for details.';
    }
  });

  Future<void> _saveLog() => _run(
    () => _saveText(
      logFileName('cleanroom', DateTime.now()),
      [
        'Band: ${_target?.name ?? '—'}',
        'Bluetooth ID: ${_target?.id ?? '—'}',
        'Firmware: ${_engine.state.firmware ?? '—'}',
        'Serial: ${_engine.state.serial ?? '—'}',
        'Battery: ${_battery ?? '—'}',
        ..._log,
      ].join('\n'),
      'Could not save the log file.',
    ),
  );

  // Linux has no share sheet: the file goes to Downloads and the path is shown.
  Future<void> _saveText(String name, String text, String failure) async {
    String? savedTo;
    final desktop = Platform.isLinux;
    final saved = await saveLogFile(
      name,
      text,
      dir: desktop ? await getDownloadsDirectory() : null,
      share: desktop ? (path) async => savedTo = path : null,
    );
    if (!saved) {
      _status = failure;
    } else if (savedTo case final path?) {
      _status = 'Saved to $path';
    }
  }

  String? get _battery {
    final battery = _engine.flashBatteryPct;
    return battery == null ? null : '${battery.round()}%';
  }

  Future<void> _exportReport() => _run(() async {
    final report = _report;
    if (report == null) return;
    final now = DateTime.now();
    await _saveText(
      logFileName('cleanroom-session', now),
      report.format(now, liveHeartRate: _liveHeartRate),
      'Could not export the session report.',
    );
  });

  Future<void> _openFlash(_Candidate target) => _run(() async {
    _resetSignals();
    await _engine.reconcileLiveStreams();
    if (!mounted || !_connected || _target != target) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FirmwareFlashScreen(
          engine: _engine,
          target: '${target.name}\n${target.id}',
          linkChanges: _linkChanges,
          onImagePickerActive: (active) => _pickingFirmware = active,
        ),
      ),
    );
  });

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _ecg;
    controller?.removeListener(_onEcgChanged);
    unawaited(
      _disconnect().catchError((Object e) => _addLog('$e')).whenComplete(() {
        controller?.dispose();
        _ecgTransport.dispose();
      }),
    );
    _keywords.dispose();
    _linkChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_tab.label),
          if (_tab == _Tab.raw || _connected)
            Text(
              _connected ? '${_target!.name} · connected' : 'No band connected',
              style: Theme.of(context).textTheme.labelMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    ),
    // Phone-width column, centred, so a wide desktop window does not stretch it.
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          key: PageStorageKey(_tab),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_status case final status?)
              Padding(padding: const EdgeInsets.all(8), child: Text(status)),
            ...switch (_tab) {
              _Tab.home => _home(),
              _Tab.health => _health(),
              _Tab.raw => _rawSignals(),
              _Tab.settings => _settings(),
            },
          ],
        ),
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab.index,
      onDestinationSelected: (value) =>
          setState(() => _tab = _Tab.values[value]),
      destinations: [
        for (final tab in _Tab.values)
          NavigationDestination(icon: Icon(tab.icon), label: tab.label),
      ],
    ),
  );

  List<Widget> _home() => [
    _section('Test band', [
      Text(
        _target == null
            ? 'No band connected'
            : '${_target!.name} · ${_engine.state.connection}',
      ),
      if (_target case final target?) ...[
        _value('Bluetooth ID', target.id),
        _value('Serial', _engine.state.serial),
        _value('Battery', _battery),
        _value('Firmware', _engine.state.firmware),
      ],
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: _loaded && !_busy && !_keywordsChanged ? _scan : null,
            child: const Text('Scan for bands'),
          ),
          if (_target != null)
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_disconnect),
              child: const Text('Disconnect'),
            ),
          if (!_loaded && !_busy)
            OutlinedButton(
              onPressed: _loadKeywords,
              child: const Text('Retry loading blocked names'),
            ),
        ],
      ),
      if (_candidates.isNotEmpty)
        const Text('Confirm the test band’s Bluetooth ID before connecting.'),
      for (final candidate in _candidates.values)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(candidate.name),
          subtitle: Text(candidate.id),
          trailing: _blocked(candidate)
              ? const Text('Blocked')
              : const Icon(Icons.chevron_right),
          onTap: _busy || _keywordsChanged || _blocked(candidate)
              ? null
              : () => _connect(candidate),
        ),
    ]),
    _section('Live heart rate', [Text(_bpm(_liveHeartRate))]),
  ];

  List<Widget> _health() {
    final report = _report;
    return [
      _section(report?.endedAt != null ? 'Last session' : 'Current session', [
        if (report == null)
          const Text('Connect a test band to start a session.')
        else ...[
          _value(
            'Latest heart rate',
            _liveHeartRate == null ? null : _bpm(_liveHeartRate),
          ),
          _value(
            'Observed range',
            report.minHeartRate == null
                ? null
                : '${report.minHeartRate}–${report.maxHeartRate} bpm',
          ),
          _value(
            'Mean heart rate',
            report.meanHeartRate == null
                ? null
                : '${report.meanHeartRate!.toStringAsFixed(1)} bpm',
          ),
          _value('Readings received', '${report.heartRateCount}'),
          _value('Valid gyroscope samples', '${report.gyroSamples}'),
          _value('Gestures detected', '${report.gestures}'),
          _value('ECG capture', report.ecgStatus),
        ],
      ]),
      _section('Session report', [
        const Text(
          'Export the band identity, session times, and observed signal summaries.',
        ),
        OutlinedButton(
          onPressed: report == null || _busy ? null : _exportReport,
          child: const Text('Export session report'),
        ),
      ]),
    ];
  }

  List<Widget> _rawSignals() {
    final target = _target;
    final ecg = _ecg;
    final reading = ecg?.isCapturing ?? false;
    final controls =
        _connected && !_busy && !_keywordsChanged && _disconnecting == null;
    final gyroAt = _gyroAt;
    final gyro =
        _gyroOn &&
            gyroAt != null &&
            DateTime.now().difference(gyroAt) < const Duration(seconds: 3)
        ? _gyro
        : null;
    final phrases = _connected
        ? _haptics.profile?.phrases ?? const <HapticPhrase>[]
        : const <HapticPhrase>[];
    final phrase =
        phrases.where((p) => p.id == _phraseId).firstOrNull ??
        phrases.firstOrNull;
    final trace = _report?.heartRateTrace;
    return [
      _section(
        'Heart rate',
        [
          _value(
            'Latest',
            _liveHeartRate == null ? null : _bpm(_liveHeartRate),
          ),
          if (_heartRateOn && trace != null && trace.length > 1)
            SizedBox(
              height: 42,
              width: double.infinity,
              child: CustomPaint(
                painter: LineChart(
                  trace,
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
        ],
        action: _signalButton(
          'heart rate',
          _heartRateOn,
          controls && !reading ? _toggleHeartRate : null,
        ),
      ),
      _section(
        'Gyroscope',
        [
          if (_gyroOn)
            _value(
              'X / Y / Z',
              gyro == null
                  ? null
                  : '${gyro.x.toStringAsFixed(1)} / ${gyro.y.toStringAsFixed(1)} / ${gyro.z.toStringAsFixed(1)} °/s',
            ),
          const Divider(),
          _sectionHeading(
            'ECG',
            OutlinedButton(
              onPressed: controls && _engine.isMaverick ? _toggleEcg : null,
              child: Text(reading ? 'Stop ECG' : 'Enable ECG'),
            ),
          ),
          Text(
            _connected && _engine.isMaverick
                ? _ecgLabel
                : 'Requires a band that supports ECG',
          ),
          if (_connected && _engine.isMaverick) ...[
            if (reading && ecg != null)
              EcgLivePreview(
                buffer: ecg.live,
                scheduler: ecg.preview,
                label: 'Live ECG signal',
                unit: 'µV',
              ),
            DropdownButton<EcgWrist>(
              value: _wrist,
              onChanged: controls && !reading
                  ? (wrist) {
                      if (wrist != null) setState(() => _wrist = wrist);
                    }
                  : null,
              items: const [
                DropdownMenuItem(
                  value: EcgWrist.left,
                  child: Text('Left wrist'),
                ),
                DropdownMenuItem(
                  value: EcgWrist.right,
                  child: Text('Right wrist'),
                ),
              ],
            ),
          ],
        ],
        action: _signalButton(
          'gyroscope',
          _gyroOn,
          controls && !reading ? _toggleGyro : null,
        ),
      ),
      _section('Haptics tap pad', [
        const Text('Tap a rhythm or play a measured pattern on the band.'),
        if (phrase != null)
          DropdownButton<String>(
            value: phrase.id,
            isExpanded: true,
            onChanged: controls && !reading
                ? (id) => setState(() => _phraseId = id)
                : null,
            items: [
              for (final p in phrases)
                DropdownMenuItem(value: p.id, child: Text(p.id)),
            ],
          ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: controls && !reading && phrase != null
                  ? () => _playPhrase(phrase)
                  : null,
              child: const Text('Play pattern'),
            ),
            OutlinedButton(
              onPressed: controls && !reading ? _tapRhythm : null,
              child: const Text('Tap a rhythm'),
            ),
          ],
        ),
      ]),
      _section('Gesture tap pad', [
        const Text('Tap the band and check which gesture it detects.'),
        Wrap(
          spacing: 6,
          children: [
            for (final slot in GestureSlots.all)
              Chip(
                label: Text(GestureSlots.nameOf(slot)),
                avatar: _gesture == GestureSlots.nameOf(slot)
                    ? const Icon(Icons.check)
                    : null,
              ),
          ],
        ),
        OutlinedButton(
          onPressed: controls
              ? () {
                  setState(() {
                    _gesturesOn = !_gesturesOn;
                    _gesture = null;
                    if (!_gesturesOn) _tapRepeat.dispose();
                  });
                }
              : null,
          child: Text(_gesturesOn ? 'Stop listening' : 'Listen for gestures'),
        ),
      ]),
      _section('Firmware', [
        _value('Installed', _connected ? _engine.state.firmware : null),
        _value('Bluetooth ID', target?.id),
        OutlinedButton(
          onPressed:
              controls && !reading && target != null && _engine.canFlashFirmware
              ? () => _openFlash(target)
              : null,
          child: const Text('Choose image'),
        ),
      ]),
    ];
  }

  List<Widget> _settings() => [
    _section('Blocked name keywords', [
      TextField(
        controller: _keywords,
        enabled: _loaded && !_busy,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(
          helperText: 'One keyword per line. Matches ignore case.',
        ),
        onChanged: (_) {
          setState(() {});
          if (_target != null && _keywordsChanged) {
            unawaited(_disconnect().catchError((Object e) => _addLog('$e')));
          }
        },
      ),
      OutlinedButton(
        onPressed: !_busy && _loaded && _keywordsChanged ? _saveKeywords : null,
        child: const Text('Save blocked names'),
      ),
    ]),
    _section('Diagnostic log', [
      OutlinedButton(
        onPressed: _busy ? null : _saveLog,
        child: const Text('Save log file'),
      ),
    ]),
  ];

  String _bpm(int? value) => value == null ? '—' : '$value bpm';

  Widget _value(String label, String? value) => Row(
    children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 8),
      Expanded(child: Text(value ?? '—', textAlign: TextAlign.end)),
    ],
  );

  bool get _keywordsChanged =>
      _keywords.text != _admission.blockedKeywords.join('\n');

  bool _blocked(_Candidate candidate) =>
      candidate.names.isEmpty ||
      _currentNames(candidate).any(_admission.blocksName);

  Iterable<String> _currentNames(_Candidate candidate) => [
    ...candidate.names,
    candidate.device.platformName,
    candidate.device.advName,
  ];

  Widget _signalButton(String signal, bool running, VoidCallback? action) {
    final label = running ? 'Stop' : 'Start';
    return OutlinedButton(
      onPressed: action,
      child: Text(label, semanticsLabel: '$label $signal'),
    );
  }

  Widget _sectionHeading(String title, Widget? action) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      ?action,
    ],
  );

  Widget _section(String title, List<Widget> children, {Widget? action}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Surface(
          pad: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionHeading(title, action),
              const SizedBox(height: 6),
              ...children,
            ],
          ),
        ),
      );
}
