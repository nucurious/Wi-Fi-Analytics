import 'dart:io';

/// Monitor profile: the tester's traffic phases (Heavy, Idle, Light, ...) and,
/// per phase, what the UE did in the background: bytes on Wi-Fi and cellular,
/// throughput, time on each network, RAT / SSID changes and signal.
///
/// Phases are set from the Test screen chips or by the timed plan
/// (Settings > Monitor phases). Every second of a Monitor session is added
/// to the current phase; the session email gets a "Phase summary" sheet.
class PhaseTracker {
  final segments = <PhaseSegment>[];

  PhaseSegment? get current => segments.isEmpty ? null : segments.last;
  String? get currentName => current?.name;

  void reset() => segments.clear();

  /// Closes the running phase and opens [name] at [t]. Same name = no change.
  bool start(String name, DateTime t, {required String source}) {
    if (current?.name == name && current?.end == null) return false;
    current?.end ??= t;
    segments.add(PhaseSegment(segments.length + 1, name, t, source));
    return true;
  }

  /// One second of the session (bytes of that second, all apps).
  void addSecond({
    required bool onWifi,
    required String network, // e.g. 'Wi-Fi SpectrumWiFi', 'LTE', 'NR_SA', 'NONE'
    int? wifiRx,
    int? wifiTx,
    int? cellRx,
    int? cellTx,
    int? wifiRssi,
    int? cellDbm,
  }) {
    final s = current;
    if (s == null || s.end != null) return;
    s.seconds++;
    if (onWifi) {
      s.wifiSeconds++;
    } else if (network != 'NONE' && network != 'Unknown') {
      s.cellSeconds++;
    } else {
      s.noNetworkSeconds++;
    }
    if (s.lastNetwork != null && s.lastNetwork != network) s.networkChanges++;
    s.lastNetwork = network;
    s.wifiRx += wifiRx ?? 0;
    s.wifiTx += wifiTx ?? 0;
    s.cellRx += cellRx ?? 0;
    s.cellTx += cellTx ?? 0;
    final down = (wifiRx ?? 0) + (cellRx ?? 0);
    final up = (wifiTx ?? 0) + (cellTx ?? 0);
    if (down > s.peakDownBytes) s.peakDownBytes = down;
    if (up > s.peakUpBytes) s.peakUpBytes = up;
    // "Active" second: over 2 kB/s either way (same threshold as Spectrum Wi-Fi visits).
    if (down + up > 2048) s.activeSeconds++;
    if (wifiRssi != null && onWifi) {
      s.rssiSum += wifiRssi;
      s.rssiN++;
      if (s.rssiMin == null || wifiRssi < s.rssiMin!) s.rssiMin = wifiRssi;
    }
    if (cellDbm != null && !onWifi) {
      s.cellSum += cellDbm;
      s.cellN++;
      if (s.cellMin == null || cellDbm < s.cellMin!) s.cellMin = cellDbm;
    }
  }

  void finish(DateTime t) => current?.end ??= t;

  static const header = [
    'phase_no', 'phase', 'set_by', 'start_local', 'end_local', 'duration_s', 'seconds_logged',
    'mb_down', 'mb_up', 'wifi_mb_down', 'wifi_mb_up', 'cell_mb_down', 'cell_mb_up',
    'mean_down_mbps', 'mean_up_mbps', 'peak_down_mbps', 'peak_up_mbps', 'active_s',
    'wifi_s', 'cellular_s', 'no_network_s', 'wifi_share_pct', 'network_changes',
    'wifi_rssi_mean_dbm', 'wifi_rssi_min_dbm', 'cell_dbm_mean', 'cell_dbm_min',
  ];

  /// Per-phase rows, then one total row per phase name (all Heavy, all Idle, ...).
  Future<File?> writeCsv(String path, String Function(DateTime) local) async {
    if (segments.isEmpty) return null;
    String q(Object? v) {
      final s = v?.toString() ?? '';
      return s.contains(',') || s.contains('"') ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final b = StringBuffer()..writeln(header.join(','));
    for (final s in segments) {
      b.writeln(s.row(local).map(q).join(','));
    }
    final names = <String>[];
    for (final s in segments) {
      if (!names.contains(s.name)) names.add(s.name);
    }
    for (final n in names) {
      final all = segments.where((s) => s.name == n).toList();
      if (all.length < 2) continue;
      final t = PhaseSegment.total(n, all);
      b.writeln(t.row(local, label: 'All $n (${all.length})').map(q).join(','));
    }
    final f = File(path);
    await f.writeAsString(b.toString());
    return f;
  }

  /// Lines for the run summary / email body.
  List<String> summaryLines() {
    if (segments.isEmpty) return const [];
    final out = <String>['Phases (${segments.length}, Phase summary sheet):'];
    for (final s in segments) {
      out.add('  ${s.no}. ${s.name.padRight(8)} ${_dur(s.durationS)}  '
          'down ${_mb(s.wifiRx + s.cellRx)} MB / up ${_mb(s.wifiTx + s.cellTx)} MB, '
          'mean ${s.meanDownMbps.toStringAsFixed(2)} / ${s.meanUpMbps.toStringAsFixed(2)} Mbps, '
          'Wi-Fi ${s.wifiSharePct.toStringAsFixed(0)}% of bytes, ${s.networkChanges} network change${s.networkChanges == 1 ? '' : 's'}');
    }
    return out;
  }

  static String _mb(int b) => (b / 1e6).toStringAsFixed(2);
  static String _dur(int s) => '${s ~/ 60}m ${(s % 60).toString().padLeft(2, '0')}s';
}

class PhaseSegment {
  final int no;
  final String name;
  final DateTime start;
  final String source; // 'Tester' | 'Plan' | 'Start'
  DateTime? end;
  int seconds = 0, wifiSeconds = 0, cellSeconds = 0, noNetworkSeconds = 0, activeSeconds = 0;
  int networkChanges = 0;
  String? lastNetwork;
  int wifiRx = 0, wifiTx = 0, cellRx = 0, cellTx = 0;
  int peakDownBytes = 0, peakUpBytes = 0;
  int rssiSum = 0, rssiN = 0, cellSum = 0, cellN = 0;
  int? rssiMin, cellMin;

  PhaseSegment(this.no, this.name, this.start, this.source);

  int get durationS => (end ?? DateTime.now()).difference(start).inSeconds;
  double get _secs => seconds == 0 ? 1 : seconds.toDouble();
  double get meanDownMbps => (wifiRx + cellRx) * 8 / 1e6 / _secs;
  double get meanUpMbps => (wifiTx + cellTx) * 8 / 1e6 / _secs;
  double get wifiSharePct {
    final all = wifiRx + wifiTx + cellRx + cellTx;
    return all == 0 ? 0 : (wifiRx + wifiTx) * 100 / all;
  }

  static PhaseSegment total(String name, List<PhaseSegment> all) {
    final t = PhaseSegment(0, name, all.first.start, 'total')..end = all.last.end;
    var dur = 0;
    for (final s in all) {
      dur += s.durationS;
      t
        ..seconds += s.seconds
        ..wifiSeconds += s.wifiSeconds
        ..cellSeconds += s.cellSeconds
        ..noNetworkSeconds += s.noNetworkSeconds
        ..activeSeconds += s.activeSeconds
        ..networkChanges += s.networkChanges
        ..wifiRx += s.wifiRx
        ..wifiTx += s.wifiTx
        ..cellRx += s.cellRx
        ..cellTx += s.cellTx
        ..rssiSum += s.rssiSum
        ..rssiN += s.rssiN
        ..cellSum += s.cellSum
        ..cellN += s.cellN;
      if (s.peakDownBytes > t.peakDownBytes) t.peakDownBytes = s.peakDownBytes;
      if (s.peakUpBytes > t.peakUpBytes) t.peakUpBytes = s.peakUpBytes;
      if (s.rssiMin != null && (t.rssiMin == null || s.rssiMin! < t.rssiMin!)) t.rssiMin = s.rssiMin;
      if (s.cellMin != null && (t.cellMin == null || s.cellMin! < t.cellMin!)) t.cellMin = s.cellMin;
    }
    t._totalDur = dur;
    return t;
  }

  int? _totalDur;

  List<Object?> row(String Function(DateTime) local, {String? label}) {
    String mb(int b) => (b / 1e6).toStringAsFixed(3);
    String f2(double v) => v.toStringAsFixed(3);
    return [
      label == null ? no : '',
      label ?? name,
      label == null ? source : '',
      label == null ? local(start) : '',
      label == null && end != null ? local(end!) : '',
      _totalDur ?? durationS,
      seconds,
      mb(wifiRx + cellRx), mb(wifiTx + cellTx),
      mb(wifiRx), mb(wifiTx), mb(cellRx), mb(cellTx),
      f2(meanDownMbps), f2(meanUpMbps),
      f2(peakDownBytes * 8 / 1e6), f2(peakUpBytes * 8 / 1e6),
      activeSeconds,
      wifiSeconds, cellSeconds, noNetworkSeconds,
      wifiSharePct.toStringAsFixed(1),
      networkChanges,
      rssiN == 0 ? '' : (rssiSum / rssiN).toStringAsFixed(1),
      rssiMin ?? '',
      cellN == 0 ? '' : (cellSum / cellN).toStringAsFixed(1),
      cellMin ?? '',
    ];
  }
}

/// Timed plan, e.g. "Heavy 10, Idle 10, Light 10, Idle 10" (minutes).
/// Returns null when the text can't be read.
List<(String, int)>? parsePhasePlan(String text) {
  final out = <(String, int)>[];
  for (final part in text.split(',')) {
    final p = part.trim();
    if (p.isEmpty) continue;
    final m = RegExp(r'^([A-Za-z][A-Za-z0-9 _-]*?)\s+(\d+(?:\.\d+)?)\s*(m|min|s|sec)?$').firstMatch(p);
    if (m == null) return null;
    final v = double.parse(m.group(2)!);
    final unit = m.group(3);
    final secs = (unit == 's' || unit == 'sec') ? v.round() : (v * 60).round();
    if (secs <= 0) return null;
    out.add((m.group(1)!.trim(), secs));
  }
  return out.isEmpty ? null : out;
}
