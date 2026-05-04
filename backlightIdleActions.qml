import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.Modules.Plugins

PluginComponent {
    id: root

    readonly property bool onBatt: BatteryService && BatteryService.batteryAvailable
        ? !BatteryService.isPluggedIn
        : false

    // Flat top-level keys — each save is independent so concurrent toggles/sliders don't clobber each other
    readonly property bool acEnabled: pluginData.acEnabled === true
    readonly property int  acTimeout: pluginData.acTimeout ?? 600
    readonly property int  acDimDisplayPercent: pluginData.acDimDisplayPercent ?? 20
    readonly property int  acDimKbdPercent: pluginData.acDimKbdPercent ?? 0

    readonly property bool battEnabled: pluginData.battEnabled === true
    readonly property int  battTimeout: pluginData.battTimeout ?? 30
    readonly property int  battDimDisplayPercent: pluginData.battDimDisplayPercent ?? 10
    readonly property int  battDimKbdPercent: pluginData.battDimKbdPercent ?? 0

    readonly property bool curEnabled: onBatt ? battEnabled : acEnabled
    readonly property int  curTimeout: onBatt ? battTimeout : acTimeout
    readonly property int  curDimDisplay: onBatt ? battDimDisplayPercent : acDimDisplayPercent
    readonly property int  curDimKbd: onBatt ? battDimKbdPercent : acDimKbdPercent

    readonly property string displayDevice: pluginData.displayDevice ?? ""
    readonly property string kbdDevice: pluginData.kbdDevice ?? ""
    // Default OFF — audioInhibit and other apps hold idle inhibitors continuously, which would permanently block dim.
    readonly property bool respectInhibitorsSetting: pluginData.respectInhibitors === true
    readonly property bool debugLog: pluginData.debugLog === true

    property int savedDisplayPct: -1
    property int savedKbdPct: -1
    property bool dimmed: false

    readonly property int fadeDurationMs: pluginData.fadeDurationMs ?? 500
    readonly property int fadeStepMs: 50

    // Fade state — tracked per device. Linear interpolation, written via timer.
    QtObject {
        id: fadeS
        property int displayFrom: -1; property int displayTo: -1; property int displayLast: -1
        property int kbdFrom: -1;     property int kbdTo: -1;     property int kbdLast: -1
        property double startMs: 0
        property bool active: false
    }
    Timer {
        id: fadeTimer
        interval: root.fadeStepMs
        repeat: true
        onTriggered: root._fadeTick()
    }

    function devName(key) {
        if (!key) return "";
        const i = key.indexOf(":");
        return i >= 0 ? key.substring(i + 1) : key;
    }
    function devClass(key) {
        if (!key) return "";
        const i = key.indexOf(":");
        return i >= 0 ? key.substring(0, i) : "";
    }

    Timer {
        running: true
        interval: 0
        onTriggered: {
            root.migrateLegacyNested();
            console.info("idleActions: daemon started."
                + " onBatt=" + root.onBatt
                + " curEnabled=" + root.curEnabled
                + " curTimeout=" + root.curTimeout
                + " displayDevice=" + root.displayDevice
                + " kbdDevice=" + root.kbdDevice
                + " respectInhibitors=" + root.respectInhibitorsSetting);
        }
    }

    function migrateLegacyNested() {
        if (!pluginService) return;
        const acN = pluginData.ac;
        const battN = pluginData.batt;
        const setIfMissing = (flatKey, val) => {
            if (val === undefined) return;
            if (pluginData[flatKey] !== undefined) return;
            console.info("idleActions: migrating legacy " + flatKey + " <- " + val);
            pluginService.savePluginData(root.pluginId, flatKey, val);
        };
        if (acN && typeof acN === "object") {
            setIfMissing("acEnabled", acN.enabled);
            setIfMissing("acTimeout", acN.timeout);
            setIfMissing("acDimDisplayPercent", acN.dimDisplayPercent);
            setIfMissing("acDimKbdPercent", acN.dimKbdPercent);
        }
        if (battN && typeof battN === "object") {
            setIfMissing("battEnabled", battN.enabled);
            setIfMissing("battTimeout", battN.timeout);
            setIfMissing("battDimDisplayPercent", battN.dimDisplayPercent);
            setIfMissing("battDimKbdPercent", battN.dimKbdPercent);
        }
    }

    onCurEnabledChanged: if (root.debugLog) console.info("idleActions: curEnabled=" + curEnabled + " (onBatt=" + onBatt + ")")
    onOnBattChanged: if (root.debugLog) console.info("idleActions: onBatt=" + onBatt + " curEnabled=" + curEnabled + " curTimeout=" + curTimeout)

    // The IdleMonitor protocol object doesn't cleanly re-arm when timeout/respectInhibitors change at runtime - this is dirty workaround to flick it on and off
    property bool _rearmGuard: false
    Timer {
        id: rearmTimer
        interval: 50
        onTriggered: root._rearmGuard = false
    }
    function _rearm() {
        if (!root.curEnabled) return;
        _rearmGuard = true;
        rearmTimer.restart();
        if (root.debugLog) console.info("idleActions: re-arming monitor (timeout=" + root.curTimeout + ")");
    }
    onCurTimeoutChanged: {
        if (root.debugLog) console.info("idleActions: curTimeout=" + curTimeout + " (onBatt=" + onBatt + ")");
        _rearm();
    }
    onRespectInhibitorsSettingChanged: _rearm()

    IdleMonitor {
        id: idleMon
        enabled: !root._rearmGuard && root.curEnabled && root.curTimeout > 0
        timeout: Math.max(1, root.curTimeout)
        respectInhibitors: root.respectInhibitorsSetting
        onIsIdleChanged: {
            if (root.debugLog) console.info("idleActions: isIdleChanged isIdle=" + isIdle
                + " timeout=" + timeout + " enabled=" + enabled);
            if (isIdle) root.applyDim();
            else root.restoreDim();
        }
        onEnabledChanged: if (root.debugLog) console.info("idleActions: monitor.enabled -> " + enabled + " timeout=" + timeout)
        onTimeoutChanged: if (root.debugLog) console.info("idleActions: monitor.timeout -> " + timeout)
    }

    // Diagnostic — logs isIdle / inhibit state every 5s
    Timer {
        running: root.debugLog && idleMon.enabled
        interval: 5000
        repeat: true
        onTriggered: {
            console.info("idleActions: heartbeat isIdle=" + idleMon.isIdle
                + " sessionInhibited=" + (typeof SessionService !== "undefined" ? SessionService.idleInhibited : "?")
                + " mediaPlaying=" + (typeof IdleService !== "undefined" ? IdleService.mediaPlaying : "?")
                + " respectInhibitors=" + idleMon.respectInhibitors);
        }
    }

    function _currentPct(deviceKey) {
        if (!deviceKey || !DisplayService) return -1;
        const m = DisplayService.deviceBrightness;
        if (!m) return -1;
        const v = m[deviceKey];
        return (typeof v === "number" && !isNaN(v)) ? Math.round(v) : -1;
    }

    function _startFade(displayFrom, displayTo, kbdFrom, kbdTo) {
        fadeS.displayFrom = displayFrom;
        fadeS.displayTo   = displayTo;
        fadeS.displayLast = -1;
        fadeS.kbdFrom = kbdFrom;
        fadeS.kbdTo   = kbdTo;
        fadeS.kbdLast = -1;
        fadeS.startMs = Date.now();
        fadeS.active = true;
        fadeTimer.start();
        _fadeTick();  // emit first frame immediately
    }

    function _fadeTick() {
        if (!fadeS.active) { fadeTimer.stop(); return; }
        const dur = Math.max(50, root.fadeDurationMs);
        const t = Math.min(1, (Date.now() - fadeS.startMs) / dur);
        if (root.displayDevice && fadeS.displayFrom >= 0 && fadeS.displayTo >= 0) {
            const pct = Math.round(fadeS.displayFrom + (fadeS.displayTo - fadeS.displayFrom) * t);
            if (pct !== fadeS.displayLast) {
                fadeS.displayLast = pct;
                DisplayService.setBrightness(pct, root.displayDevice, true);
            }
        }
        if (root.kbdDevice && fadeS.kbdFrom >= 0 && fadeS.kbdTo >= 0) {
            const pct = Math.round(fadeS.kbdFrom + (fadeS.kbdTo - fadeS.kbdFrom) * t);
            if (pct !== fadeS.kbdLast) {
                fadeS.kbdLast = pct;
                DisplayService.setBrightness(pct, root.kbdDevice, true);
            }
        }
        if (t >= 1) {
            fadeS.active = false;
            fadeTimer.stop();
        }
    }

    function applyDim() {
        if (root.dimmed) return;
        if (!root.displayDevice && !root.kbdDevice) {
            console.info("idleActions: applyDim skipped — no devices configured");
            return;
        }

        if (root.displayDevice) root.savedDisplayPct = _currentPct(root.displayDevice);
        if (root.kbdDevice)     root.savedKbdPct = _currentPct(root.kbdDevice);

        if (root.debugLog) console.info("idleActions: dim fade " + root.fadeDurationMs + "ms"
            + " display " + root.savedDisplayPct + "%->" + root.curDimDisplay + "%"
            + " kbd " + root.savedKbdPct + "%->" + root.curDimKbd + "%");

        _startFade(
            root.displayDevice ? root.savedDisplayPct : -1, root.displayDevice ? root.curDimDisplay : -1,
            root.kbdDevice     ? root.savedKbdPct     : -1, root.kbdDevice     ? root.curDimKbd     : -1
        );
        root.dimmed = true;
    }

    function restoreDim() {
        if (!root.dimmed) return;

        const displayNow = _currentPct(root.displayDevice);
        const kbdNow     = _currentPct(root.kbdDevice);

        if (root.debugLog) console.info("idleActions: restore fade " + root.fadeDurationMs + "ms"
            + " display " + displayNow + "%->" + root.savedDisplayPct + "%"
            + " kbd " + kbdNow + "%->" + root.savedKbdPct + "%");

        _startFade(
            (root.displayDevice && root.savedDisplayPct >= 0) ? displayNow : -1,
            (root.displayDevice && root.savedDisplayPct >= 0) ? root.savedDisplayPct : -1,
            (root.kbdDevice && root.savedKbdPct >= 0) ? kbdNow : -1,
            (root.kbdDevice && root.savedKbdPct >= 0) ? root.savedKbdPct : -1
        );

        root.dimmed = false;
        clearSavedTimer.restart();
    }
    Timer {
        id: clearSavedTimer
        interval: root.fadeDurationMs + 100
        onTriggered: { root.savedDisplayPct = -1; root.savedKbdPct = -1; }
    }
}
