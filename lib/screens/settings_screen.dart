import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_config.dart';
import '../app_state.dart';
import '../iperf/server_pool.dart';
import '../services/background_keeper.dart';
import '../services/phase_tracker.dart';
import '../util/host_address.dart';


/// Error text for an address that can't be right, or null if it looks fine.
String? hostProblem(String raw, {bool required = true}) {
  final (host, _) = splitHostPort(raw);
  if (host.isEmpty) return required ? 'Required' : null;
  if (':'.allMatches(host).length >= 2 && InternetAddress.tryParse(host) == null) {
    return 'Not a valid IPv6 address. Check for a typo, and leave the port out';
  }
  if (RegExp(r'[^A-Za-z0-9.:%_-]').hasMatch(host)) return 'Address has characters that do not belong in it';
  return null;
}


class SettingsScreen extends StatefulWidget {
  final AppState state;
  const SettingsScreen({super.key, required this.state});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _host, _port, _tcpDur, _tcpPar, _udpMbps, _udpDur, _udpPar, _udpPkt;
  late TextEditingController _twHost, _twPort, _latRate, _twPkt, _pingHost, _latDur, _repeatGap, _walkSettle, _walkGap;
  late bool _keepOn, _logTrack, _latOn, _repeat, _walkRoam, _email, _rotate, _logcat, _hmno, _spWifi;
  late bool _walkBack, _autoRec, _weather, _phaseAuto;
  late TextEditingController _emailTo, _smtpUser, _smtpPass, _imei, _locCode, _lcMb, _lcParts, _spSsids, _scanSec;
  late String _env, _callRole;
  late TextEditingController _pairId, _phasePlan;
  bool _showPass = false;
  late String _driveDir;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_maybeLoad);
    _maybeLoad();
  }

  @override
  void dispose() {
    _autoSave?.cancel();
    widget.state.removeListener(_maybeLoad);
    super.dispose();
  }

  void _maybeLoad() {
    // The role can also be changed on the Test screen: keep this screen's copy in step,
    // or its next auto-save would put the old role back.
    if (_loaded && _callRole != widget.state.settings.callRole && !(_autoSave?.isActive ?? false)) {
      setState(() => _callRole = widget.state.settings.callRole);
    }
    if (_loaded || !widget.state.initialized) return;
    final s = widget.state.settings;
    _host = TextEditingController(text: s.host);
    _port = TextEditingController(text: '${s.port}');
    _tcpDur = TextEditingController(text: '${s.tcpDuration}');
    _tcpPar = TextEditingController(text: '${s.tcpParallel}');
    _udpMbps = TextEditingController(text: _num(s.udpMbps));
    _udpDur = TextEditingController(text: '${s.udpDuration}');
    _udpPar = TextEditingController(text: '${s.udpParallel}');
    _udpPkt = TextEditingController(text: '${s.udpPacketBytes}');
    _keepOn = s.keepScreenOn;
    _logTrack = s.logGpsTrack;
    _latOn = s.latencyDuringTests;
    _twHost = TextEditingController(text: s.twampHost);
    _twPort = TextEditingController(text: '${s.twampPort}');
    _latRate = TextEditingController(text: '${s.latencyRateHz}');
    _twPkt = TextEditingController(text: '${s.twampPacketBytes}');
    _pingHost = TextEditingController(text: s.pingHost);
    _latDur = TextEditingController(text: '${s.latencyDuration}');
    _repeat = s.repeatUntilStopped;
    _rotate = s.rotateServers;
    _logcat = s.recordLogcat;
    _hmno = s.hmnoGeofence;
    _spWifi = s.spectrumWifi;
    _spSsids = TextEditingController(text: s.spectrumSsids);
    _scanSec = TextEditingController(text: '${s.wifiScanSeconds}');
    _lcMb = TextEditingController(text: '${s.logcatPartMb}');
    _lcParts = TextEditingController(text: '${s.logcatParts}');
    _repeatGap = TextEditingController(text: '${s.repeatIntervalSeconds}');
    _driveDir = s.driveUdpDirection;
    _walkSettle = TextEditingController(text: '${s.walkSettleSeconds}');
    _walkGap = TextEditingController(text: '${s.walkMinGapSeconds}');
    _walkRoam = s.walkTriggerOnRoam;
    _walkBack = s.walkBackToBack;
    _email = s.emailResults;
    _emailTo = TextEditingController(text: s.emailTo);
    _smtpUser = TextEditingController(text: s.smtpUser);
    _smtpPass = TextEditingController(text: s.smtpPassword);
    _imei = TextEditingController(text: s.imeiLast4);
    _locCode = TextEditingController(text: s.locationCode);
    _env = s.testEnvironment;
    _callRole = s.callRole;
    _autoRec = s.autoScreenRecord;
    _weather = s.logWeather;
    _pairId = TextEditingController(text: s.pairId);
    _phaseAuto = s.monitorAutoPhases;
    _phasePlan = TextEditingController(text: s.monitorPlan);
    setState(() => _loaded = true);
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  Timer? _autoSave;

  /// Saves a moment after each edit, so a change counts even if "Save settings"
  /// isn't tapped (a UDP duration of 0 that was never saved ran 30 s tests).
  void _scheduleAutoSave() {
    _autoSave?.cancel();
    _autoSave = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) _save(silent: true);
    });
  }

  Future<void> _save({bool silent = false}) async {
    if (!_formKey.currentState!.validate()) return;
    // Accept "address:port" / "[IPv6]:port": move the port to its own field.
    final (host, typedPort) = splitHostPort(_host.text);
    final port = typedPort ?? int.parse(_port.text);
    final (twHost, typedTwPort) = splitHostPort(_twHost.text);
    final twPort = typedTwPort ?? int.parse(_twPort.text);
    setState(() {
      _host.text = host;
      _port.text = '$port';
      _twHost.text = twHost;
      _twPort.text = '$twPort';
    });
    await widget.state.updateSettings(Settings(
      host: host,
      port: port,
      tcpDuration: int.parse(_tcpDur.text),
      tcpParallel: int.parse(_tcpPar.text),
      udpMbps: double.parse(_udpMbps.text),
      udpDuration: int.parse(_udpDur.text),
      udpParallel: int.parse(_udpPar.text),
      udpPacketBytes: int.parse(_udpPkt.text),
      keepScreenOn: _keepOn,
      logGpsTrack: _logTrack,
      latencyDuringTests: _latOn,
      twampHost: twHost,
      twampPort: twPort,
      latencyRateHz: int.parse(_latRate.text),
      twampPacketBytes: int.parse(_twPkt.text),
      pingHost: _pingHost.text.trim(),
      latencyDuration: int.parse(_latDur.text),
      repeatUntilStopped: _repeat,
      repeatIntervalSeconds: int.parse(_repeatGap.text),
      driveUdpDirection: _driveDir,
      walkSettleSeconds: int.parse(_walkSettle.text),
      walkMinGapSeconds: int.parse(_walkGap.text),
      walkTriggerOnRoam: _walkRoam,
      walkBackToBack: _walkBack,
      emailResults: _email,
      emailTo: _emailTo.text.trim(),
      smtpUser: _smtpUser.text.trim(),
      smtpPassword: _smtpPass.text.trim(),
      imeiLast4: _imei.text.trim(),
      rotateServers: _rotate,
      recordLogcat: _logcat,
      hmnoGeofence: _hmno,
      spectrumWifi: _spWifi,
      spectrumSsids: _spSsids.text.trim(),
      wifiScanSeconds: int.parse(_scanSec.text),
      logcatPartMb: int.parse(_lcMb.text),
      logcatParts: int.parse(_lcParts.text),
      testEnvironment: _env,
      locationCode: _locCode.text.trim().toUpperCase(),
      pairId: _pairId.text.trim().toUpperCase(),
      callRole: _callRole,
      autoScreenRecord: _autoRec,
      logWeather: _weather,
      monitorAutoPhases: _phaseAuto,
      monitorPlan: _phasePlan.text.trim().isEmpty ? Settings.defaultMonitorPlan : _phasePlan.text.trim(),
    ));
    if (!mounted) return;
    if (silent) return;
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Settings saved')));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return Form(
      key: _formKey,
      onChanged: _scheduleAutoSave,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          _section('iperf3 server'),
          TextFormField(
            controller: _host,
            decoration: const InputDecoration(
              labelText: 'Server address',
              hintText: '203.0.113.10, 2600:1234::10 or iperf.example.com',
              helperText: 'Address only; the port goes below (address:port is also accepted)',
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
            validator: (v) => hostProblem(v ?? ''),
          ),
          _intField(_port, 'Port', min: 1, max: 65535, helper: 'iperf3 default is 5201'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final p in publicServers)
                ActionChip(
                  label: Text(p.udp ? p.name : '${p.name} · no UDP'),
                  onPressed: () {
                    setState(() {
                      _host.text = p.host;
                      _port.text = '${p.firstPort}';
                    });
                    _scheduleAutoSave();
                  },
                ),
            ],
          ),
          Text('Tap to fill in; changes save by themselves. You can still edit the fields. '
              '"no UDP" servers work for speed tests and Walk, not for UDP streams or Drive.',
              style: Theme.of(context).textTheme.bodySmall),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Switch servers when a test can\'t start'),
            subtitle: const Text('If the server is busy, down or unreachable, tries its next port, then the next '
                'public server (Dallas, Chicago, Atlanta, Boston). Those failures are left out of the results '
                'and listed on a separate "Server failures" sheet.'),
            value: _rotate,
            onChanged: (v) {
              setState(() => _rotate = v);
              _scheduleAutoSave();
            },
          ),
          const SizedBox(height: 16),
          _section('Speed test (TCP)'),
          _intField(_tcpDur, 'Duration per direction (seconds)', min: 3, max: 120),
          _intField(_tcpPar, 'Parallel streams', min: 1, max: 16, helper: '4–8 gives the most accurate cellular speeds'),
          const SizedBox(height: 16),
          _section('UDP stream'),
          TextFormField(
            controller: _udpMbps,
            decoration: const InputDecoration(labelText: 'Target bitrate (Mbps)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) {
              final d = double.tryParse(v ?? '');
              if (d == null || d <= 0 || d > 2000) return 'Enter 0.1 to 2000';
              return null;
            },
          ),
          _intField(_udpDur, 'Duration (seconds, 0 = run until stopped)', min: 0, max: 86400),
          _intField(_udpPar, 'Parallel streams', min: 1, max: 8),
          _intField(_udpPkt, 'Packet size (bytes)', min: 64, max: 1472, helper: '1200 avoids fragmentation on most networks'),
          const SizedBox(height: 16),
          _section('Latency (TWAMP)'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Measure latency during every test'),
            subtitle: const Text('Runs alongside speed and UDP tests; writes twamp.csv'),
            value: _latOn,
            onChanged: (v) {
              setState(() => _latOn = v);
              _scheduleAutoSave();
            },
          ),
          TextFormField(
            controller: _twHost,
            decoration: const InputDecoration(
              labelText: 'TWAMP reflector address',
              hintText: 'Leave blank to use ping (Android)',
              helperText: 'TWAMP-Light / STAMP reflector, e.g. twampy responder',
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
            validator: (v) => hostProblem(v ?? '', required: false),
          ),
          _intField(_twPort, 'Reflector UDP port', min: 1, max: 65535, helper: 'TWAMP default is 862'),
          _intField(_latRate, 'Packets per second', min: 1, max: 50, helper: 'Ping is limited to 5 per second'),
          _intField(_twPkt, 'TWAMP packet size (bytes)', min: 41, max: 1472),
          TextFormField(
            controller: _pingHost,
            decoration: const InputDecoration(
              labelText: 'Ping host (fallback, Android only)',
              helperText: 'Used when no reflector is set. Not available on iPhone',
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          _intField(_latDur, 'Latency test duration (seconds, 0 = until stopped)', min: 0, max: 86400),
          const SizedBox(height: 16),
          _section('Drive profile'),
          const Text('Latency + one continuous UDP stream (bitrate and packet size from UDP stream above).'),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'download', label: Text('UDP download'), icon: Icon(Icons.south)),
              ButtonSegment(value: 'upload', label: Text('UDP upload'), icon: Icon(Icons.north)),
            ],
            selected: {_driveDir},
            onSelectionChanged: (v) {
              setState(() => _driveDir = v.first);
              _scheduleAutoSave();
            },
          ),
          const SizedBox(height: 16),
          _section('Walk profile'),
          _intField(_walkSettle, 'Wait after joining Wi-Fi (seconds)', min: 0, max: 120,
              helper: 'Lets Wi-Fi finish connecting before the speed test'),
          _intField(_walkGap, 'Minimum time between speed tests (seconds)', min: 0, max: 3600),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Also test when moving to a new AP'),
            subtitle: const Text('Roams between APs on the same Wi-Fi network (Android only)'),
            value: _walkRoam,
            onChanged: (v) {
              setState(() => _walkRoam = v);
              _scheduleAutoSave();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep testing while on Wi-Fi'),
            subtitle: const Text('Starts another download + upload as soon as the minimum time above has passed, '
                'as long as the phone stays on Wi-Fi with internet. Set the minimum time to 0 for back-to-back tests.'),
            value: _walkBack,
            onChanged: (v) {
              setState(() => _walkBack = v);
              _scheduleAutoSave();
            },
          ),
          const SizedBox(height: 16),
          _section('Email results'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Email results when a session stops'),
            subtitle: const Text('Only that session\'s rows, gzip-compressed. Queued and retried if there is no signal'),
            value: _email,
            onChanged: (v) {
              setState(() => _email = v);
              _scheduleAutoSave();
            },
          ),
          TextFormField(
            controller: _emailTo,
            decoration: const InputDecoration(labelText: 'Send to'),
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
          ),
          TextFormField(
            controller: _smtpUser,
            decoration: const InputDecoration(labelText: 'Sender Gmail address', hintText: 'a Gmail account used only for sending'),
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
          ),
          TextFormField(
            controller: _smtpPass,
            obscureText: !_showPass,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Gmail app password',
              helperText: 'Google Account > Security > App passwords (needs 2-Step Verification). Stored on this phone',
              helperMaxLines: 2,
              suffixIcon: IconButton(
                icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showPass = !_showPass),
              ),
            ),
          ),
          TextFormField(
            controller: _imei,
            decoration: InputDecoration(
              labelText: 'IMEI last 4 digits (for file names)',
              helperText: 'Dial *#06# to see the IMEI. It is the last part of the file name.',
              helperMaxLines: 2,
            ),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
          ),
          const SizedBox(height: 16),
          _section('File names'),
          Text('Now: ${widget.state.fileName()}', style: Theme.of(context).textTheme.bodyMedium),
          Text('Field/Lab _ make _ model _ build (last 4) _ profile _ location _ IMEI (last 4) _ date-time. '
              'Lab only for the Lab profile; everything else is Field.',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Text('Environment in file names', style: Theme.of(context).textTheme.bodyMedium),
          Text('Auto = Lab only for the Lab profile. Choose Lab for runs in a lab or RF chamber with any profile.',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'auto', label: Text('Auto')),
              ButtonSegment(value: 'field', label: Text('Field')),
              ButtonSegment(value: 'lab', label: Text('Lab')),
            ],
            selected: {_env},
            onSelectionChanged: (v) {
              setState(() => _env = v.first);
              _scheduleAutoSave();
            },
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _locCode,
            decoration: const InputDecoration(
              labelText: 'Location code (optional)',
              hintText: 'DAL, HEN, ATL, CLT, MAC, DEN ...',
              helperText: 'Blank = nearest market to the site, else to GPS',
            ),
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(6)],
          ),
          const SizedBox(height: 16),
          _section('Monitor phases'),
          Text('Monitor profile: your own traffic in phases (Heavy, Idle, Light ...). Tap the chips on the Test screen as '
              'each phase starts, or let a timed plan set them. Each second\'s row carries the phase and the session '
              'email gets a Phase summary sheet (MB, Mbps, time on Wi-Fi / cellular, network changes, signal per phase).',
              style: Theme.of(context).textTheme.bodySmall),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Timed phase plan'),
            subtitle: const Text('Phases change on their own and the session stops after the last one. Tapping a chip hands control back to you'),
            value: _phaseAuto,
            onChanged: (v) {
              setState(() => _phaseAuto = v);
              _scheduleAutoSave();
            },
          ),
          TextFormField(
            controller: _phasePlan,
            enabled: _phaseAuto,
            decoration: const InputDecoration(
              labelText: 'Plan (name and minutes, comma-separated)',
              hintText: Settings.defaultMonitorPlan,
              helperText: 'e.g. Heavy 10, Idle 10, Light 10, Idle 10   (use 30s for seconds)',
            ),
            validator: (v) => !_phaseAuto || parsePhasePlan(v ?? '') != null ? null : 'Use name and minutes, e.g. Heavy 10, Idle 5',
          ),
          const SizedBox(height: 8),
          _section('Call pair'),
          Text('For two-phone call tests. The Pair ID and role go into the file names, so the two phones\' files can be matched at HQ.',
              style: Theme.of(context).textTheme.bodySmall),
          TextFormField(
            controller: _pairId,
            decoration: const InputDecoration(labelText: 'Pair ID (optional)', hintText: 'P1, P2 ...'),
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(6)],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final r in AppState.callRoles)
                ChoiceChip(
                  label: Text(r.isEmpty ? 'None' : r),
                  selected: _callRole == r,
                  onSelected: (_) {
                    setState(() => _callRole = r);
                    _scheduleAutoSave();
                  },
                ),
            ],
          ),
          if (kVideoCall && Platform.isAndroid)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Record screen when a session starts'),
              subtitle: const Text('Asks to record as the test starts; tap Start now on the phone\'s prompt. The recording stops with the session and goes into the run folder'),
              value: _autoRec,
              onChanged: (v) {
                setState(() => _autoRec = v);
                _scheduleAutoSave();
              },
            ),
          const SizedBox(height: 16),
          _section('Long runs (overnight / weekend)'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Repeat until stopped'),
            subtitle: const Text('Runs the test again and again, and restarts it after errors or network changes'),
            value: _repeat,
            onChanged: (v) {
              setState(() => _repeat = v);
              _scheduleAutoSave();
            },
          ),
          _intField(_repeatGap, 'Pause between rounds (seconds)', min: 0, max: 86400,
              helper: 'e.g. 900 = a speed test every 15 minutes'),
          const SizedBox(height: 16),
          _section('Logging'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Spectrum HMNO CBRS geofence'),
            subtitle: const Text('Logs entering and leaving the 541 HMNO CBRS areas (GeoFence_20260708.json) '
                'on the Geofence sheet, and adds it to dual-SIM rows. Saved sites are always geofences.'),
            value: _hmno,
            onChanged: (v) {
              setState(() => _hmno = v);
              _scheduleAutoSave();
            },
          ),
          if (Platform.isAndroid)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Spectrum Mobile Wi-Fi: scans, join time, time on it'),
              subtitle: const Text('Logs every scan that hears a Spectrum SSID, the time from first heard to connected '
                  '(with association, authentication and IP steps), and time and traffic on it.'),
              value: _spWifi,
              onChanged: (v) {
                setState(() => _spWifi = v);
                _scheduleAutoSave();
              },
            ),
          if (Platform.isAndroid && _spWifi)
            TextFormField(
              controller: _spSsids,
              decoration: const InputDecoration(
                  labelText: 'Spectrum SSIDs',
                  helperText: 'Comma-separated; an SSID containing any of these counts (not case-sensitive). '
                      'Passpoint networks run by "Spectrum" always count.',
                  helperMaxLines: 3),
            ),
          if (Platform.isAndroid && _spWifi)
            _intField(_scanSec, 'Ask for a Wi-Fi scan every (seconds, 0 = phone\'s own scans only)', min: 0, max: 3600,
                helper: 'Android allows an app 4 scans per 2 minutes (30 s). For faster scans turn off '
                    'Developer options > Wi-Fi scan throttling.'),
          if (kLogcat && Platform.isAndroid)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Record adb logs (logcat) during tests'),
              subtitle: const Text('Saved per session (gzip) and emailed with the results. See the Data tab for access and Export adb logs.'),
              value: _logcat,
              onChanged: (v) {
              setState(() => _logcat = v);
              _scheduleAutoSave();
            },
            ),
          if (kLogcat && Platform.isAndroid)
            _intField(_lcMb, 'Logcat file size (MB)', min: 1, max: 1024,
                helper: '64 MB gzips to ~6 MB and fits in email. 1024 = same as the .bat (1 GB files, too big to email)'),
          if (kLogcat && Platform.isAndroid)
            _intField(_lcParts, 'Logcat files to keep', min: 1, max: 99,
                helper: 'When full, the oldest file is overwritten (logcat -n). 64 MB x 50 = 3.2 GB max'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Log outside weather'),
            subtitle: const Text('Temperature, humidity and wind at the start and end of each session, in the summary. '
                'Sends the position (rounded to about 1 km) to open-meteo.com'),
            value: _weather,
            onChanged: (v) {
              setState(() => _weather = v);
              _scheduleAutoSave();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep screen on during tests'),
            subtitle: const Text('Recommended: tests and GPS pause if the phone locks'),
            value: _keepOn,
            onChanged: (v) {
              setState(() => _keepOn = v);
              _scheduleAutoSave();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Log GPS track every second'),
            subtitle: const Text('Writes gps_track.csv while the app is open'),
            value: _logTrack,
            onChanged: (v) {
              setState(() => _logTrack = v);
              _scheduleAutoSave();
            },
          ),
          const SizedBox(height: 16),
          SizedBox(height: 52, child: FilledButton(onPressed: _save, child: const Text('Save settings'))),
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _intField(TextEditingController c, String label, {required int min, required int max, String? helper}) {
    return TextFormField(
      controller: c,
      decoration: InputDecoration(labelText: label, helperText: helper),
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      validator: (v) {
        final n = int.tryParse(v ?? '');
        if (n == null || n < min || n > max) return 'Enter $min to $max';
        return null;
      },
    );
  }
}
