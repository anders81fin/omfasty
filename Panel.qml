import QtQuick
import QtQuick.Controls
import Quickshell.Io
import qs.Ui
import qs.Commons

// Intermittent-fasting timer: bar pill shows elapsed/remaining time while a
// fast is running (or the eating-window countup once it ends), popup has
// start/stop, fasting:eating ratio presets, a progress bar, a playful
// physiology-stage commentary, and a short streak/history readout. State
// lives outside the shell in fasting-cli.py (~/.local/state/omarchy-fasting/),
// so it survives shell restarts and stays simple to inspect/edit by hand.
Panel {
  id: root
  moduleName: "anders81fin.omfasty"
  ipcTarget: "anders81fin.omfasty"

  // Fasting:eating ratio presets. All but the joke entry sum to 24h, so the
  // eating-window target is simply derived as 24 - targetHours.
  readonly property var presets: [
    { hours: 14, label: "14:10" },
    { hours: 16, label: "16:8" },
    { hours: 18, label: "18:6" },
    { hours: 20, label: "20:4" },
    { hours: 22, label: "22:2" },
    { hours: 24, label: "UMAD?" }
  ]

  // Font Awesome glyphs from the bar's nerd-font. Plain glyphs (not emoji)
  // so they paint in the theme foreground/accent like every other bar icon.
  readonly property string iconIdle: ""       // utensils
  readonly property string iconDone: ""       // check
  readonly property string iconHistoryPartial: "" // circle (dot)
  // Base glyph under the icon stack: eating-window utensils normally, the
  // checkmark once a fast hits its target. A diagonal strike draws on top of
  // this (never the checkmark) whenever a fast is actively running.
  readonly property string baseIcon: targetReached ? iconDone : iconIdle
  readonly property bool showBan: fasting && !targetReached

  property bool fasting: false
  // Nothing is counting. Distinct from "no history yet": the user can stop the
  // clock at any point and land back here, so this cannot be derived from
  // lastEnd alone.
  property bool idle: true
  property int startedAt: 0
  property real targetHours: 16
  property int streak: 0
  property var history: []
  property var longestHistory: []
  property int lastEnd: 0
  property int nowEpoch: Math.floor(Date.now() / 1000)

  // Editing the start of a running fast. The draft is separate from startedAt
  // so that the periodic status refresh cannot overwrite what is being typed.
  property bool editingStart: false
  property string startDraft: ""
  property bool startSaveFailed: false
  // Same limit as fasting-cli.py.
  readonly property int maxBackdateSeconds: 14 * 86400
  // The moments the typed clock time can stand for, and which one is the
  // default. startShift is how many of them the arrows have stepped away.
  readonly property var startOptions: editingStart
    ? startCandidates(startDraft, startedAt, lastEnd, nowEpoch) : ({ list: [], pick: 0 })
  property int startShift: 0
  readonly property int startIndex: startOptions.pick + startShift
  // The moment the draft stands for, or 0 if it cannot be used.
  readonly property int draftStart: startOptions.list[startIndex] || 0
  // An action clicked while the previous one was still running.
  property var queuedAction: null

  // Highest whole-hour mark already notified for, so the hourly nudge
  // fires once per boundary instead of once per second. Reset whenever a
  // new fast or eating window starts, seeded to the current progress (not
  // 0) so resuming after a shell restart doesn't replay every hour missed
  // while nothing was watching.
  property int lastNotifiedFastHour: 0
  property int lastNotifiedEatingHour: 0

  readonly property real elapsedHours: fasting ? Math.max(0, (nowEpoch - startedAt) / 3600) : 0
  readonly property real progressFraction: targetHours > 0 ? Math.min(1, elapsedHours / targetHours) : 0
  readonly property bool targetReached: fasting && elapsedHours >= targetHours

  readonly property real eatingTargetHours: Math.max(0, 24 - targetHours)
  readonly property bool hasEatingHistory: !fasting && !idle && lastEnd > 0
  readonly property real eatingElapsedHours: hasEatingHistory ? Math.max(0, (nowEpoch - lastEnd) / 3600) : 0

  function formatHm(hours) {
    var totalMinutes = Math.max(0, Math.round(hours * 60))
    var h = Math.floor(totalMinutes / 60)
    var m = totalMinutes % 60
    return h + ":" + (m < 10 ? "0" : "") + m
  }

  // "HH:MM" -> every moment with that clock time that could be the start, in
  // order: not in the future, not before the previous fast ended, not too far
  // back. `pick` is the current start if that already reads the same -- saving
  // an untouched draft must never move it, however old it is or whichever side
  // of a DST change it is on -- and otherwise the one nearest to it.
  // Built from local date fields, not by adding 86400 s, because of DST.
  function startCandidates(text, current, previousEnd, now) {
    var none = { list: [], pick: 0 }
    var m = /^\s*(\d{1,2})[:.](\d{2})\s*$/.exec(text)
    if (!m) return none
    var hour = Number(m[1])
    var minute = Number(m[2])
    if (hour > 23 || minute > 59) return none

    function reads(epoch) {
      var d = new Date(epoch * 1000)
      return d.getHours() === hour && d.getMinutes() === minute
    }

    var earliest = Math.max(previousEnd, now - maxBackdateSeconds)
    var today = new Date(now * 1000)
    var list = []
    for (var back = 15; back >= 0; back--) {
      var first = Math.floor(new Date(today.getFullYear(), today.getMonth(), today.getDate() - back, hour, minute).getTime() / 1000)
      // The hour repeated in autumn happens twice; look on both sides, as
      // which of the two Date picks is up to the engine.
      var around = [first - 3600, first, first + 3600]
      for (var i = 0; i < around.length; i++) {
        var candidate = around[i]
        if (!reads(candidate) || Math.floor(candidate / 60) === Math.floor(current / 60)) continue
        if (candidate < previousEnd && Math.floor(candidate / 60) === Math.floor(previousEnd / 60))
          candidate = previousEnd
        if (candidate >= earliest && candidate <= now) list.push(candidate)
      }
    }

    var unchanged = reads(current)
    if (unchanged) list.push(current)
    list.sort(function(x, y) { return x - y })

    var pick = 0
    for (var j = 1; j < list.length; j++)
      if (Math.abs(list[j] - current) < Math.abs(list[pick] - current)) pick = j
    return { list: list, pick: pick }
  }

  function dayLabel(epoch) {
    var then = new Date(epoch * 1000)
    var now = new Date(nowEpoch * 1000)
    var days = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate())
      - new Date(then.getFullYear(), then.getMonth(), then.getDate())) / 86400000)
    if (days === 0) return "today"
    if (days === 1) return "yesterday"
    return Qt.formatDate(then, "d.M.")
  }

  function clockLabel(epoch) {
    return Qt.formatTime(new Date(epoch * 1000), "HH:mm")
  }

  function beginEditStart() {
    startDraft = clockLabel(startedAt)
    startShift = 0
    startSaveFailed = false
    editingStart = true
    Qt.callLater(function() {
      startField.text = root.startDraft
      startField.selectAll()
      startField.forceActiveFocus()
    })
  }

  function cancelEditStart() {
    if (!editingStart) return
    editingStart = false
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  // The editor stays open until a status reply carries the new start.
  function saveStart() {
    if (draftStart === 0 || startProc.running) return
    if (draftStart === startedAt) {
      cancelEditStart()
      return
    }
    startSaveFailed = false
    runAction(["started", String(draftStart)])
  }

  // All state changes share one Process, and setting running on a busy one
  // does nothing, so a click made meanwhile is held and run afterwards.
  function runAction(args) {
    if (startProc.running) {
      queuedAction = args
      return
    }
    startProc.command = [root.scriptPath()].concat(args)
    startProc.running = true
  }

  function runQueuedAction() {
    var args = queuedAction
    queuedAction = null
    if (args) runAction(args)
  }

  function hoursSince(epoch) {
    return Math.floor(Math.max(0, Date.now() / 1000 - epoch) / 3600)
  }

  // Mark every hour already passed as notified. Computed from the stored
  // values rather than from elapsedHours and friends, which may not have been
  // re-evaluated yet: a stale, larger value would swallow the next nudges.
  function reseedNudges() {
    lastNotifiedFastHour = fasting ? hoursSince(startedAt) : 0
    lastNotifiedEatingHour = !fasting && !idle && lastEnd > 0 ? hoursSince(lastEnd) : 0
  }

  // Tongue-in-cheek physiology timeline. Hour thresholds are the usual
  // rough IF folklore, not medical advice — this is a bar widget, not a lab.
  function fastingStage(hours) {
    if (hours < 4) return { title: "Fresh from the table", blurb: "blood sugar's still up from that last meal" }
    if (hours < 8) return { title: "Glycogen cruise control", blurb: "burning through the liver's sugar stash" }
    if (hours < 12) return { title: "Tank running low", blurb: "glycogen reserves are thinning out" }
    if (hours < 18) return { title: "Metabolic switch flipping", blurb: "body's starting to eye the fat reserves" }
    if (hours < 24) return { title: "Ketosis kicking in", blurb: "fat's becoming the fuel of choice" }
    if (hours < 36) return { title: "Deep ketosis", blurb: "you're basically a furnace now" }
    if (hours < 48) return { title: "Autophagy o'clock", blurb: "cells are grabbing their brooms" }
    return { title: "Legendary autophagy", blurb: "full cellular renovation crew, hard hats on" }
  }

  function eatingStage(hoursElapsed, targetHrs) {
    if (targetHrs <= 0) return { title: "Zero eating window", blurb: "UMAD picked the nuclear option, respect" }
    var remaining = targetHrs - hoursElapsed
    if (remaining > targetHrs * 0.5) return { title: "Fueling up", blurb: "eat well, the fast comes back around" }
    if (remaining > 0) return { title: "Window closing soon", blurb: "last orders, plan that final bite" }
    return { title: "Into overtime", blurb: "window's technically closed, no judgment" }
  }

  // Hourly desktop-notification flavor text — same tongue-in-cheek tone as
  // the stage commentary above, just short enough for a notification body.
  function fastHourMessages(hours) {
    var remaining = targetHours - hours
    return [
      "Hour " + hours + " down. Willpower: still fully charged.",
      hours + "h fasted — glycogen's quietly packing its bags.",
      "Still going at " + hours + "h. Future you says thanks.",
      hours + (hours === 1 ? " hour" : " hours") + " in. Hunger's just a suggestion at this point.",
      "Clocked " + hours + "h fasting. Cells are taking notes for the cleanup crew.",
      remaining > 0
        ? hours + "h down, " + remaining + "h to go. Onward."
        : hours + "h down, past the target and still going. Onward."
    ]
  }

  function eatingHourMessages(hours) {
    return [
      hours + "h into the eating window — get some food in before the fast's back on.",
      "Eating window: " + hours + "h used. The clock's ticking toward the next fast.",
      hours + "h in — refuel now, the fast doesn't wait around.",
      "Still got food on the table? " + hours + "h into the window already.",
      hours + "h eating so far. Don't let the window close on an empty plate."
    ]
  }

  function randomOf(list) {
    return list[Math.floor(Math.random() * list.length)]
  }

  // Routed through the CLI rather than calling notify-send directly. The bar
  // is instantiated once per monitor, so on a multi-monitor desktop every copy
  // of this widget reaches the same whole hour at the same moment; the CLI
  // claims the hour so only one of them actually sends anything.
  function notify(kind, hour, title, body) {
    notifyProc.command = [root.scriptPath(), "nudge", kind, String(hour), title, body]
    notifyProc.running = true
  }

  readonly property string heroTitle: fasting ? "Fasting" : (hasEatingHistory ? "Eating window" : "Ready when you are")

  readonly property string heroStats: fasting
    ? (formatHm(elapsedHours) + " / " + targetHours + "h")
    : (hasEatingHistory ? (formatHm(eatingElapsedHours) + " / " + formatHm(eatingTargetHours) + "h") : "")

  readonly property string heroBlurb: {
    if (fasting) {
      var fs = fastingStage(elapsedHours)
      return (targetReached ? "Target smashed! " : "") + fs.title + " — " + fs.blurb + "."
    }
    if (hasEatingHistory) {
      var es = eatingStage(eatingElapsedHours, eatingTargetHours)
      return es.title + " — " + es.blurb + (streak > 0 ? (". Streak: " + streak + ".") : ".")
    }
    return "Pick a ratio below and let's go."
  }

  function scriptPath() {
    return Qt.resolvedUrl("fasting-cli.py").toString().replace("file://", "")
  }

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function applyStatus(json) {
    var data
    try { data = JSON.parse(json) } catch (e) { return }
    if (!data) return
    root.fasting = !!data.fasting
    root.idle = !!data.idle
    root.startedAt = data.startedAt || 0
    root.targetHours = data.targetHours || 16
    root.streak = data.streak || 0
    root.lastEnd = data.lastEnd || 0
    root.history = data.history || []
    root.longestHistory = data.longestHistory || []
    root.nowEpoch = Math.floor(Date.now() / 1000)
  }

  function start(hours) {
    runAction(["start", String(hours)])
  }

  function setTarget(hours) {
    runAction(["target", String(hours)])
  }

  function stop() {
    runAction(["stop"])
  }

  // Stop the clock without recording anything — discards a running fast, or
  // closes the eating window. Deliberately not wired to the primary button:
  // ending a fast should stay the easy path, and losing a 20h fast to a
  // mis-tap should not.
  function stopCounter() {
    runAction(["idle"])
  }

  Component.onCompleted: refresh()

  onOpenedChanged: {
    if (opened) refresh()
    else cancelEditStart()
  }

  onFastingChanged: if (!fasting) cancelEditStart()

  // Seed the "already notified up to here" marks to the current progress
  // rather than 0 whenever a fresh fast/eating-window shows up in a status
  // reply (fast just started, fast just ended, or the shell just restarted
  // mid-fast) — otherwise the first tick after that would fire one nudge
  // per hour already elapsed.
  onStartedAtChanged: {
    reseedNudges()
    cancelEditStart()
  }
  onLastEndChanged: reseedNudges()
  // Leaving idle can hand the eating window a hours-old anchor without lastEnd
  // itself changing, so reseed here too or the next tick replays every hour of
  // it as a notification.
  onIdleChanged: reseedNudges()

  // Live 1s tick drives both the fasting countup and the eating-window
  // countup; the CLI round-trip only happens on open, on actions, and every
  // 60s in case another surface (e.g. a terminal) changed the state file
  // underneath the shell. Piggybacks the hourly notification check since
  // both need the same up-to-date clock.
  Timer {
    interval: 1000
    running: true
    repeat: true
    onTriggered: {
      root.nowEpoch = Math.floor(Date.now() / 1000)

      if (root.fasting) {
        var fh = Math.floor(root.elapsedHours)
        if (fh > root.lastNotifiedFastHour) {
          root.lastNotifiedFastHour = fh
          root.notify("fast", fh, "omfasty — " + fh + "h fasting", root.randomOf(root.fastHourMessages(fh)))
        }
      } else if (root.hasEatingHistory) {
        var eh = Math.floor(root.eatingElapsedHours)
        if (eh > root.lastNotifiedEatingHour) {
          root.lastNotifiedEatingHour = eh
          root.notify("eating", eh, "omfasty — " + eh + "h eating", root.randomOf(root.eatingHourMessages(eh)))
        }
      }
    }
  }

  Timer {
    interval: 60000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProc
    command: [root.scriptPath(), "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
  }

  Process {
    id: startProc
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        if (root.editingStart && command[1] === "started") root.startSaveFailed = true
        // A refusal usually means this bar's picture of the state is stale.
        root.refresh()
      }
      Qt.callLater(root.runQueuedAction)
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
  }

  // Fire-and-forget hourly nudge. Silently a no-op if notify-send (or a
  // notification daemon to receive it) isn't installed — never blocks the
  // timer or the rest of the widget.
  Process {
    id: notifyProc
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Plain WidgetButton (not BarIconButton) because this pill's content is
  // variable-width (icon + elapsed time) and the icon itself is a two-layer
  // stack (utensils + prohibition ring while fasting), not a single glyph
  // in a fixed-slot font button. WidgetButton still owns hover/tooltip/click
  // handling and click-target registration; its own label is hidden and
  // fixedWidth mirrors the custom content's measured width instead, which is
  // what keeps this from overlapping the next bar widget as the elapsed time
  // grows.
  WidgetButton {
    id: button
    bar: root.bar
    labelVisible: false
    text: ""
    hasVisualContent: true
    fixedWidth: contentRow.implicitWidth + scaledHorizontalMargin * 2
    useActiveColor: true
    activeColor: Color.accent
    active: root.targetReached
    tooltipText: root.fasting
      ? (root.formatHm(root.elapsedHours) + " / " + root.targetHours + "h — " + root.fastingStage(root.elapsedHours).title)
      : (root.hasEatingHistory
        ? (root.formatHm(root.eatingElapsedHours) + " / " + root.formatHm(root.eatingTargetHours) + "h eating window")
        : "No fast running")
    onPressed: function(b) { root.toggle() }

    Row {
      id: contentRow
      anchors.centerIn: parent
      spacing: Style.space(4)

      // Base glyph (utensils, or the checkmark once the target is hit) with
      // a single diagonal strike across it while a fast is actively running
      // — same utensils icon the eating-window state uses, just struck
      // through, so the two states read as one family. A rotated bar instead
      // of a circle-slash glyph: a full prohibition ring read as too busy at
      // bar-icon size.
      Item {
        width: baseGlyph.implicitWidth
        height: baseGlyph.implicitHeight
        anchors.verticalCenter: parent.verticalCenter

        Text {
          id: baseGlyph
          textFormat: Text.PlainText
          text: root.targetReached ? root.iconDone : root.iconIdle
          color: button.active && button.useActiveColor ? button.activeColor : button.foreground
          font.family: root.bar.fontFamily
          font.pixelSize: Style.bar.iconFont
        }

        Rectangle {
          visible: root.fasting && !root.targetReached
          anchors.centerIn: parent
          width: Math.max(parent.width, parent.height) * 1.25
          height: Math.max(2, Style.bar.iconFont * 0.16)
          radius: height / 2
          rotation: -45
          color: button.active && button.useActiveColor ? button.activeColor : button.foreground
        }
      }

      Text {
        visible: root.fasting || root.hasEatingHistory
        textFormat: Text.PlainText
        text: root.fasting ? root.formatHm(root.elapsedHours) : root.formatHm(root.eatingElapsedHours)
        color: button.active && button.useActiveColor ? button.activeColor : button.foreground
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(300))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(520))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.editingStart
      onCloseRequested: root.close()

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: column.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff

        Column {
          id: column
          // Bound to the viewport's own reported width (not just "parent.width")
          // so it matches what the scrollbar reservation actually leaves —
          // same pattern the first-party panels use. A width that's off by a
          // fraction here is what left preset-grid cells with a sub-pixel
          // left edge that 125%/150% scaling could round away entirely.
          width: scrollArea.availableWidth
          spacing: Style.space(14)

          // ---------- Banner ----------
          // Pixel-art wordmark, hand-picked by the plugin's author — a fixed
          // asset rather than a transcoded glyph, so it matches exactly.
          Image {
            id: banner
            source: Qt.resolvedUrl("omfasty-logo.png")
            anchors.horizontalCenter: parent.horizontalCenter
            fillMode: Image.PreserveAspectFit
            smooth: false // keep the pixel edges crisp when scaled, no blur
            width: Math.min(parent.width * 0.85, 220)
            height: sourceSize.width > 0 ? width * (sourceSize.height / sourceSize.width) : 0
          }

          PanelSeparator {
            foreground: root.bar.foreground
          }

          // ---------- Hero ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)

            // Same icon stack as the bar pill, just at display size: base
            // glyph (utensils, or the checkmark once the target is hit) with
            // a single diagonal strike across it while a fast is actively
            // running, instead of a full prohibition ring.
            Item {
              id: heroIcon
              width: heroBaseGlyph.implicitWidth
              height: heroBaseGlyph.implicitHeight
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter

              Text {
                id: heroBaseGlyph
                textFormat: Text.PlainText
                text: root.baseIcon
                color: root.targetReached ? Color.accent : root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.display
              }

              Rectangle {
                visible: root.showBan
                anchors.centerIn: parent
                width: Math.max(parent.width, parent.height) * 1.25
                height: Math.max(2, Style.font.display * 0.16)
                radius: height / 2
                rotation: -45
                color: root.bar.foreground
              }
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                text: root.heroTitle
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                width: parent.width
                elide: Text.ElideRight
              }

              Text {
                visible: root.heroStats !== ""
                textFormat: Text.PlainText
                text: root.heroStats
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                width: parent.width
                elide: Text.ElideRight
              }

              Row {
                visible: root.fasting && !root.editingStart
                spacing: Style.space(6)

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Started " + (root.dayLabel(root.startedAt) === "today" ? "" : root.dayLabel(root.startedAt) + " ")
                    + root.clockLabel(root.startedAt)
                  color: Qt.darker(root.bar.foreground, 1.4)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                }

                PanelActionButton {
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\uf040" // pencil
                  tooltipText: "Edit start time"
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  fontSize: Style.font.caption
                  onClicked: root.beginEditStart()
                }
              }

              Column {
                visible: root.editingStart
                width: parent.width
                spacing: Style.space(4)

                Row {
                  spacing: Style.spacing.xs

                  TextField {
                    id: startField
                    width: Style.space(64)
                    anchors.verticalCenter: parent.verticalCenter
                    placeholderText: "HH:MM"
                    foreground: root.bar.foreground
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                    onTextChanged: if (root.editingStart) {
                      root.startDraft = text
                      root.startShift = 0
                      root.startSaveFailed = false
                    }
                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Escape) {
                        root.cancelEditStart()
                        event.accepted = true
                      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        root.saveStart()
                        event.accepted = true
                      }
                    }
                  }

                  Button {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Save"
                    fontSize: Style.font.caption
                    foreground: root.bar.foreground
                    fontFamily: root.bar.fontFamily
                    horizontalPadding: Style.spacing.sm
                    bordered: true
                    enabled: root.draftStart !== 0 && !startProc.running
                    opacity: enabled ? 1.0 : 0.5
                    onClicked: root.saveStart()
                  }

                  Button {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Cancel"
                    fontSize: Style.font.caption
                    foreground: root.bar.foreground
                    fontFamily: root.bar.fontFamily
                    horizontalPadding: Style.spacing.sm
                    bordered: true
                    onClicked: root.cancelEditStart()
                  }
                }

                Row {
                  id: previewRow
                  width: parent.width
                  spacing: Style.spacing.xs
                  readonly property bool steppable: !root.startSaveFailed && root.draftStart !== 0
                    && root.startOptions.list.length > 1

                  PanelActionButton {
                    id: earlierButton
                    visible: previewRow.steppable
                    enabled: root.startIndex > 0
                    iconText: "\uf053" // chevron left
                    tooltipText: "Earlier day"
                    foreground: root.bar.foreground
                    fontFamily: root.bar.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.startShift -= 1
                  }

                  Text {
                    width: previewRow.steppable
                      ? previewRow.width - earlierButton.width - laterButton.width - previewRow.spacing * 2
                      : previewRow.width
                    anchors.verticalCenter: parent.verticalCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: root.startSaveFailed ? "Couldn't save that time."
                      : root.draftStart === 0 ? "Enter a past time as HH:MM, after your last fast ended."
                      : "→ " + root.dayLabel(root.draftStart) + " " + root.clockLabel(root.draftStart)
                        + " · " + root.formatHm((root.nowEpoch - root.draftStart) / 3600) + " fasted"
                    color: Qt.darker(root.bar.foreground, 1.4)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                  }

                  PanelActionButton {
                    id: laterButton
                    visible: previewRow.steppable
                    enabled: root.startIndex < root.startOptions.list.length - 1
                    iconText: "\uf054" // chevron right
                    tooltipText: "Later day"
                    foreground: root.bar.foreground
                    fontFamily: root.bar.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.startShift += 1
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                text: root.heroBlurb
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                width: parent.width
                wrapMode: Text.WordWrap
              }
            }
          }

          // ---------- Progress ----------
          PanelSeparator {
            visible: root.fasting
            foreground: root.bar.foreground
          }

          Item {
            visible: root.fasting
            width: parent.width
            implicitHeight: Style.space(8)

            Rectangle {
              id: barTrack
              anchors.fill: parent
              radius: height / 2
              color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.12)
            }

            Rectangle {
              anchors.left: barTrack.left
              anchors.verticalCenter: barTrack.verticalCenter
              height: barTrack.height
              radius: barTrack.radius
              color: Color.accent
              width: Math.max(barTrack.height, barTrack.width * root.progressFraction)

              Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
            }
          }

          // ---------- Target presets ----------
          PanelSeparator {
            foreground: root.bar.foreground
          }

          Column {
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: "FASTING : EATING"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            Grid {
              id: presetRow
              width: parent.width
              columns: 3

              // Grid positions column N at N * (cellWidth + spacing) in LOGICAL
              // pixels. Under a fractional display scale (125%, 150%...) that's
              // only a whole DEVICE pixel if cellWidth+spacing, scaled, is
              // itself a whole number — otherwise each column boundary lands on
              // a sub-pixel device position and antialiasing paints the left
              // edge there at partial coverage (looks like a missing/faint
              // border, worse than the right edge of the same button). So the
              // spacing and cell width are built up FROM whole device pixels
              // and converted back, guaranteeing every boundary is exact.
              readonly property real dpr: Screen.devicePixelRatio || 1
              readonly property real spacingPx: Math.round(Style.spacing.xs * dpr) / dpr
              spacing: spacingPx
              readonly property real cellWidth: Math.floor((width - spacingPx * (columns - 1)) / columns * dpr) / dpr

              Repeater {
                model: root.presets

                Button {
                  required property var modelData
                  width: presetRow.cellWidth
                  text: modelData.label
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: Style.spacing.controlPaddingY
                  bordered: true
                  active: root.targetHours === modelData.hours
                  enabled: !root.fasting
                  opacity: enabled ? 1.0 : 0.5
                  onClicked: root.setTarget(modelData.hours)
                }
              }
            }
          }

          // ---------- Action ----------
          PanelSeparator {
            foreground: root.bar.foreground
          }

          // Primary action plus, whenever something is actually counting, a
          // narrower way out that records nothing. In the idle state there is
          // nothing to stop, so the primary button takes the full width and
          // the row looks exactly as it did before this feature existed.
          Row {
            id: actionRow
            width: parent.width
            spacing: Style.spacing.xs

            readonly property bool counting: root.fasting || root.hasEatingHistory
            readonly property real stopWidth: Math.round(width * 0.34)

            Button {
              width: actionRow.counting
                ? actionRow.width - actionRow.stopWidth - actionRow.spacing
                : actionRow.width
              text: root.fasting ? "End fast" : "Start fast (" + root.targetHours + "h)"
              fontSize: Style.font.body
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              horizontalPadding: Style.spacing.controlPaddingX
              verticalPadding: Style.spacing.controlPaddingY
              bordered: true
              onClicked: root.fasting ? root.stop() : root.start(root.targetHours)
            }

            // "Discard" while fasting, because that is what it does to the
            // fast; "Stop" during the eating window, where there is nothing to
            // throw away.
            Button {
              visible: actionRow.counting
              width: actionRow.stopWidth
              text: root.fasting ? "Discard" : "Stop"
              fontSize: Style.font.body
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.controlPaddingY
              bordered: true
              opacity: 0.75
              onClicked: root.stopCounter()
            }
          }

          // ---------- History ----------
          PanelSeparator {
            visible: root.history.length > 0 || root.longestHistory.length > 0
            foreground: root.bar.foreground
          }

          Column {
            visible: root.history.length > 0
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: "RECENT"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            Repeater {
              model: root.history

              Item {
                required property var modelData
                width: column.width
                implicitHeight: historyRow.implicitHeight

                Row {
                  id: historyRow
                  width: parent.width
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    text: modelData.actualHours >= modelData.targetHours ? root.iconDone : root.iconHistoryPartial
                    color: root.bar.foreground
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.body
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: Qt.formatDate(new Date(modelData.end * 1000), "d.M.")
                      + "  " + modelData.actualHours.toFixed(1) + "h / " + modelData.targetHours + "h"
                    color: Qt.darker(root.bar.foreground, 1.2)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          // ---------- Longest fasts ----------
          Column {
            visible: root.longestHistory.length > 0
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: "LONGEST"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            Repeater {
              model: root.longestHistory

              Item {
                required property var modelData
                width: column.width
                implicitHeight: longestRow.implicitHeight

                Row {
                  id: longestRow
                  width: parent.width
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    text: modelData.actualHours >= modelData.targetHours ? root.iconDone : root.iconHistoryPartial
                    color: root.bar.foreground
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.body
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: Qt.formatDate(new Date(modelData.end * 1000), "d.M.")
                      + "  " + modelData.actualHours.toFixed(1) + "h / " + modelData.targetHours + "h"
                    color: Qt.darker(root.bar.foreground, 1.2)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          Item {
            width: parent.width
            height: Style.space(4)
          }
        }
      }
    }
  }
}
