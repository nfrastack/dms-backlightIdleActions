## 1.1.3 2026-12-02 <code at nfrastack dot com>

   ### Changed
      - use friendly device names in discovery

## 1.1.2 2026-12-02 <code at nfrastack dot com>

   ### Fixed
      - read brightness map from brightnessservice instead of displayservice facade which no longer forwards it
      - write dim/restore levels through brightnessservice directly
      - log known brightness keys when a device reading misses in verbose mode

## 1.1.1 2026-12-01 <code at nfrastack dot com>

   ### Fixed
      - migrate settings ui from removed dankcard to dcard for dms 2.2 compatibility
      - migrate remaining dank widgets to d widgets (dbutton, dtoggle, dslider, ddropdown, dicon)
      - use starticon instead of deprecated lefticon on sliders
      - replace removed idleservice.mediaplaying with mpriscontroller active player state in heartbeat log

## 1.1.0 2026-09-30 <code at nfrastack dot com>

   ### Changed
      - Use Theme tokens for button and icon sizes
      - Use dms cards for AC and battery profiles
      - cleanup leftover development migration work

## 1.0.0 2026-05-03 <code at nfrastack dot com>

   ### Added
      - Initial release
      - Native `Quickshell.Wayland.IdleMonitor` daemon (no hypridle / swayidle)
      - Per-AC and per-battery dim profiles with independent timeouts
      - Reactive AC/battery profile switching
      - Snapshot-and-restore of pre-dim brightness with `brightnessctl -r` fallback
      - Smooth fade between current and target brightness
      - Bar-pill timeout slider capped to DMS's `*MonitorTimeout - 1` so dim always fires before blank
      - Verbose-log toggle gating diagnostic output (heartbeat, profile changes, monitor state)
      - "Respect idle inhibitors" toggle to bypass any Wayland-level inhibitor
