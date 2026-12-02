import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "backlightIdleActions"

    property var pluginData: ({})
    function _reloadPluginData() {
        try {
            if (pluginService && pluginId)
                pluginData = SettingsData.getPluginSettingsForPlugin(pluginId);
        } catch (e) {
            console.warn("backlightIdleActions settings: pluginData reload failed:", e);
        }
    }
    Connections {
        target: pluginService
        enabled: pluginService !== null
        function onPluginDataChanged(changedPluginId) {
            if (changedPluginId === root.pluginId) root._reloadPluginData();
        }
    }

    Connections {
        target: root
        function onPluginServiceChanged() { root._reloadPluginData(); }
    }
    Timer {
        running: true
        interval: 0
        onTriggered: root._reloadPluginData()
    }

    property var deviceList: pluginData.deviceList ?? []
    property bool refreshing: false
    property string refreshError: ""

    Process {
        id: refreshProc
        command: ["dms", "brightness", "list"]
        running: false

        property string buffer: ""

        stdout: SplitParser {
            onRead: data => { refreshProc.buffer += data + "\n"; }
        }

        onRunningChanged: {
            if (running) {
                buffer = "";
                root.refreshing = true;
                root.refreshError = "";
                return;
            }
            root.refreshing = false;
            const parsed = parseBrightnessList(buffer);
            if (parsed.length === 0) {
                sysfsScan.running = true;
            } else {
                pluginService.savePluginData("backlightIdleActions", "deviceList", parsed);
                root.deviceList = parsed;
                displayLoader.active = false; displayLoader.active = true;
                kbdLoader.active = false; kbdLoader.active = true;
            }
        }
    }

    Process {
        id: sysfsScan
        command: [ "sh", "-c",
                   "for d in /sys/class/backlight/*; do [ -d \"$d\" ] && echo \"backlight:$(basename $d)\"; done; " +
                   "for d in /sys/class/leds/*; do [ -d \"$d\" ] && echo \"leds:$(basename $d)\"; done"]
        running: false
        property string buffer: ""
        stdout: SplitParser {
            onRead: data => { sysfsScan.buffer += data + "\n"; }
        }
        onRunningChanged: {
            if (running) { buffer = ""; return; }
            const lines = buffer.split("\n").map(l => l.trim()).filter(l => l.length > 0);
            const parsed = lines.map(l => ({ id: l, name: friendlyDeviceName(l, l.substring(0, l.indexOf(":")), "") }));
            if (parsed.length === 0) {
                root.refreshError = "No devices found via dms brightness list or sysfs.";
                return;
            }
            pluginService.savePluginData("backlightIdleActions", "deviceList", parsed);
            root.deviceList = parsed;
            displayLoader.active = false; displayLoader.active = true;
            kbdLoader.active = false; kbdLoader.active = true;
        }
    }

    function friendlyDeviceName(id, deviceClass, rawName) {
        const full = (rawName || id.substring(id.indexOf(":") + 1) || id).trim();
        if (full.indexOf("kbd_backlight") >= 0) return "Keyboard backlight";
        const short = full.indexOf("::") >= 0 ? full.substring(full.lastIndexOf("::") + 2) : full;
        const pretty = short.replace(/_/g, " ").replace(/\b\w/g, c => c.toUpperCase());
        if (deviceClass === "backlight") return pretty + " (display)";
        if (deviceClass === "ddc") return pretty + " (monitor)";
        if (deviceClass === "software") return pretty + " (software)";
        return pretty + " (led)";
    }

    function parseBrightnessList(text) {
        const out = [];
        const lines = text.split("\n");
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (!line || line.length === 0) continue;
            if (line.indexOf("Device") === 0) continue;
            if (line.indexOf("─") >= 0 || line.indexOf("---") === 0) continue;
            const m = line.match(/^(\S+)\s+(\S+)\s+(\S.*?)\s+(\S+)\s*$/);
            if (m) {
                out.push({ id: m[1], name: friendlyDeviceName(m[1], m[2], m[3]) });
            } else {
                const tok = line.trim().split(/\s+/)[0];
                if (tok && tok.indexOf(":") > 0) out.push({ id: tok, name: friendlyDeviceName(tok, tok.substring(0, tok.indexOf(":")), "") });
            }
        }
        return out;
    }

    Component.onCompleted: {
        if (!pluginData.deviceList || pluginData.deviceList.length === 0) {
            refreshProc.running = true;
        }
    }

    readonly property string noneSentinel: "(none)"

    function deviceOptions() {
        const all = (root.deviceList || []).map(d => d.id);
        return [root.noneSentinel].concat(all);
    }

    function fromSentinel(v) { return v === root.noneSentinel ? "" : v; }
    function toSentinel(v)   { return (v === undefined || v === null || v === "") ? root.noneSentinel : v; }

    StyledText {
        width: parent.width
        text: "Backlight Idle Actions"
        font.pixelSize: Appearance.fontSize.large
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        text: "Pre-blank dim layer. On idle, dims display + keyboard backlight silently; on resume, restores. " +
              "DMS's existing AC/battery monitor-off, lock, and suspend timeouts continue to handle blanking. "
        font.pixelSize: Appearance.fontSize.small
        color: Theme.surfaceVariantText
    }

    Row {
        spacing: Theme.spacingS

        DButton {
            text: root.refreshing ? "Refreshing..." : "Refresh devices"
            iconName: "refresh"
            buttonHeight: Theme.buttonHeightXXS
            horizontalPadding: Theme.spacingS
            iconSize: Theme.iconSizeSmall
            enabled: !root.refreshing
            onClicked: refreshProc.running = true
        }

        StyledText {
            anchors.verticalCenter: parent.verticalCenter
            text: root.deviceList.length > 0
                ? root.deviceList.length + " device(s) detected"
                : (root.refreshError || "No devices yet")
            font.pixelSize: Appearance.fontSize.small
            color: root.refreshError ? Theme.error : Theme.surfaceVariantText
        }
    }

    Loader {
        id: displayLoader
        width: parent.width
        active: true
        sourceComponent: DDropdown {
            text: "Display backlight device"
            description: "Usually backlight:* - pick (none) to skip"
            enableFuzzySearch: true
            dropdownWidth: 360
            options: root.deviceOptions()
            currentValue: root.toSentinel(pluginData.displayDevice)
            onValueChanged: value => root.saveValue("displayDevice", root.fromSentinel(value))
        }
    }

    Loader {
        id: kbdLoader
        width: parent.width
        active: true
        sourceComponent: DDropdown {
            text: "Keyboard backlight device"
            description: "Usually leds:*::kbd_backlight - pick (none) to skip"
            enableFuzzySearch: true
            dropdownWidth: 360
            options: root.deviceOptions()
            currentValue: root.toSentinel(pluginData.kbdDevice)
            onValueChanged: value => root.saveValue("kbdDevice", root.fromSentinel(value))
        }
    }

    DCard {
        width: parent.width
        implicitHeight: acColumn.implicitHeight + pad * 2
        pad: Theme.spacingM

        Column {
            id: acColumn
            width: parent.width
            spacing: Theme.spacingM

            Row {
                spacing: Theme.spacingS
                DIcon { name: "power"; size: Theme.iconSizeSmall; color: Theme.surfaceText
                           anchors.verticalCenter: parent.verticalCenter }
                StyledText {
                    text: "On AC"
                    font.pixelSize: Appearance.fontSize.normal
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            DToggle {
                width: parent.width
                text: "Enable pre-blank dim"
                checked: pluginData.acEnabled === true
                onToggled: isChecked => {
                    checked = isChecked;
                    root.saveValue("acEnabled", isChecked);
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Idle timeout"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                StyledText {
                    text: (SettingsData?.acMonitorTimeout ?? 0) > 0
                        ? "Capped at DMS AC monitor-off (" + SettingsData.acMonitorTimeout + "s) so dim fires before blank."
                        : "DMS AC monitor-off is disabled - no upper cap."
                    font.pixelSize: Appearance.fontSize.small
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
                DSlider {
                    width: parent.width
                    value: pluginData.acTimeout ?? 600
                    minimum: 5
                    maximum: (SettingsData?.acMonitorTimeout ?? 0) > 0
                        ? Math.max(5, SettingsData.acMonitorTimeout - 1)
                        : 1800
                    unit: "s"
                    startIcon: "schedule"
                    onSliderDragFinished: v => root.saveValue("acTimeout", v)
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Display dim percent"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                DSlider {
                    width: parent.width
                    value: pluginData.acDimDisplayPercent ?? 20
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    startIcon: "brightness_5"
                    onSliderDragFinished: v => root.saveValue("acDimDisplayPercent", v)
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Keyboard dim percent"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                DSlider {
                    width: parent.width
                    value: pluginData.acDimKbdPercent ?? 0
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    startIcon: "keyboard"
                    onSliderDragFinished: v => root.saveValue("acDimKbdPercent", v)
                }
            }
        }
    }

    DCard {
        width: parent.width
        implicitHeight: battColumn.implicitHeight + pad * 2
        pad: Theme.spacingM

        Column {
            id: battColumn
            width: parent.width
            spacing: Theme.spacingM

            Row {
                spacing: Theme.spacingS
                DIcon { name: "battery_full"; size: Theme.iconSizeSmall; color: Theme.surfaceText
                           anchors.verticalCenter: parent.verticalCenter }
                StyledText {
                    text: "On Battery"
                    font.pixelSize: Appearance.fontSize.normal
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            DToggle {
                width: parent.width
                text: "Enable pre-blank dim"
                checked: pluginData.battEnabled === true
                onToggled: isChecked => {
                    checked = isChecked;
                    root.saveValue("battEnabled", isChecked);
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Idle timeout"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                StyledText {
                    text: (SettingsData?.batteryMonitorTimeout ?? 0) > 0
                        ? "Capped at DMS battery monitor-off (" + SettingsData.batteryMonitorTimeout + "s) so dim fires before blank."
                        : "DMS battery monitor-off is disabled - no upper cap."
                    font.pixelSize: Appearance.fontSize.small
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
                DSlider {
                    width: parent.width
                    value: pluginData.battTimeout ?? 30
                    minimum: 5
                    maximum: (SettingsData?.batteryMonitorTimeout ?? 0) > 0
                        ? Math.max(5, SettingsData.batteryMonitorTimeout - 1)
                        : 1800
                    unit: "s"
                    startIcon: "schedule"
                    onSliderDragFinished: v => root.saveValue("battTimeout", v)
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Display dim percent"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                DSlider {
                    width: parent.width
                    value: pluginData.battDimDisplayPercent ?? 10
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    startIcon: "brightness_5"
                    onSliderDragFinished: v => root.saveValue("battDimDisplayPercent", v)
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS
                StyledText { text: "Keyboard dim percent"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
                DSlider {
                    width: parent.width
                    value: pluginData.battDimKbdPercent ?? 0
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    startIcon: "keyboard"
                    onSliderDragFinished: v => root.saveValue("battDimKbdPercent", v)
                }
            }
        }
    }

    // Behaviour --

    Column {
        width: parent.width
        spacing: Theme.spacingXS
        StyledText { text: "Fade duration"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
        StyledText {
            text: "How long the dim/restore animation takes. 0 disables the fade."
            font.pixelSize: Appearance.fontSize.small
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            width: parent.width
        }
        DSlider {
            width: parent.width
            value: pluginData.fadeDurationMs ?? 500
            minimum: 0
            maximum: 3000
            unit: "ms"
            startIcon: "animation"
            onSliderDragFinished: v => root.saveValue("fadeDurationMs", v)
        }
    }

    DToggle {
        width: parent.width
        text: "Respect idle inhibitors"
        description: "When ON, dim is suppressed while any app holds an idle inhibitor (audioInhibit while MPRIS is playing, vlc, audio, etc.). Default OFF so dim always fires - you probably want this."
        checked: pluginData.respectInhibitors === true
        onToggled: isChecked => {
            checked = isChecked;
            root.saveValue("respectInhibitors", isChecked);
        }
    }

    DToggle {
        width: parent.width
        text: "Verbose log"
        description: "Print detailed messages to quickshell stderr (journalctl --user -t quickshell)"
        checked: pluginData.debugLog === true
        onToggled: isChecked => {
            checked = isChecked;
            root.saveValue("debugLog", isChecked);
        }
    }

    // Status
    Row {
        spacing: Theme.spacingS
        StyledText {
            text: "Power state:"
            font.pixelSize: Appearance.fontSize.small
            color: Theme.surfaceVariantText
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            text: BatteryService && BatteryService.batteryAvailable
                ? (BatteryService.isPluggedIn ? "AC" : "Battery")
                : "Unknown"
            font.pixelSize: Appearance.fontSize.small
            font.weight: Font.Medium
            color: Theme.surfaceText
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
