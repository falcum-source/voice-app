// The call on the lock screen and in the Dynamic Island while you're in voice (the app starts and updates it:
// Runner/CallActivityManager.swift, from lib/call_activity.dart). It looks like the app: its accent colour, near-black
// panels, and with frosted glass on, see-through with the accent's soft glows behind (AppBackground in theme.dart).
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct CallActivityBundle: WidgetBundle {
  var body: some Widget {
    CallActivityWidget()
    if #available(iOS 17.0, *) { ReplayActivityWidget() }
    if #available(iOS 18.0, *) { ReplayControl() }
  }
}

// The app's colours (theme.dart).
private let danger = Color(red: 0xF0 / 255, green: 0x47 / 255, blue: 0x5A / 255)
private let panel = Color(red: 0x15 / 255, green: 0x16 / 255, blue: 0x19 / 255)
private let muted = Color(red: 0xB6 / 255, green: 0xBB / 255, blue: 0xC5 / 255)

private extension CallActivityAttributes.ContentState {
  var title: String { dm ? "Call with \(room)" : room }

  var accentColor: Color { Color(argb: accent) }

  /// The accent with its hue turned by [shift] degrees, for the glows.
  func glow(_ shift: Double, _ alpha: Double) -> Color {
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(argb: accent).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    let hue = (Double(h) + shift / 360).truncatingRemainder(dividingBy: 1)
    return Color(hue: hue < 0 ? hue + 1 : hue, saturation: Double(s) * 0.9, brightness: Double(b), opacity: alpha)
  }

  var pictureImage: UIImage? { picture.flatMap { UIImage(data: $0) } }

  var micIcon: String {
    if deafened { return "speaker.slash.fill" }
    return micOn ? "mic.fill" : "mic.slash.fill"
  }

  var micColor: Color { micOn && !deafened ? accentColor : danger }

  var statusText: String? {
    switch status {
    case "connecting": return "Connecting…"
    case "reconnecting": return "Reconnecting…"
    default: return nil
    }
  }

  /// "ben, sam and 2 others", or nil when you're alone.
  var others: String? {
    let rest = count - 1
    if rest <= 0 { return "Just you" }
    if names.isEmpty { return rest == 1 ? "1 other" : "\(rest) others" }
    let shown = names.prefix(3)
    let more = rest - shown.count
    return shown.joined(separator: ", ") + (more > 0 ? " +\(more)" : "")
  }
}

struct CallActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: CallActivityAttributes.self) { context in
      LockScreenCall(state: context.state)
        // Frosted: a faint dark tint, so iOS's blur of the lock screen shows through (as the app's glass does).
        .activityBackgroundTint(context.state.frosted ? Color.black.opacity(0.35) : panel)
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let state = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          CallIcon(state: state, size: 40)
            .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Trailing(state: state, size: 40)
            .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          VStack(alignment: .leading, spacing: 2) {
            Text(state.title)
              .font(.headline)
              .lineLimit(1)
            Subtitle(state: state)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(spacing: 8) {
            if let others = state.others {
              Text(others)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            CallButtons(state: state)
          }
          .padding(.horizontal, 4)
        }
      } compactLeading: {
        Image(systemName: state.micIcon)
          .foregroundStyle(state.micColor)
      } compactTrailing: {
        Text(state.since, style: .timer)
          .monospacedDigit()
          .font(.caption.weight(.semibold))
          .foregroundStyle(state.accentColor)
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 46)
      } minimal: {
        Image(systemName: state.micIcon)
          .foregroundStyle(state.micColor)
      }
      .keylineTint(state.accentColor)
    }
  }
}

private struct LockScreenCall: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 12) {
        CallIcon(state: state, size: 44)
        VStack(alignment: .leading, spacing: 2) {
          Text(state.title)
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
          Subtitle(state: state)
        }
        Spacer(minLength: 8)
        Trailing(state: state, size: 44)
      }
      if let others = state.others {
        Text(others)
          .font(.subheadline)
          .foregroundStyle(muted)
          .lineLimit(1)
      }
      CallButtons(state: state)
    }
    .padding(16)
    .background { if state.frosted { Glows(state: state) } }
  }
}

/// The soft glows behind frosted glass, in the accent colour and the colours next to it (AppBackground in theme.dart).
private struct Glows: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    GeometryReader { geo in
      let r = max(geo.size.width, geo.size.height)
      ZStack {
        RadialGradient(colors: [state.glow(0, 0.38), .clear], center: UnitPoint(x: 0, y: -0.05), startRadius: 0, endRadius: r * 0.7)
        RadialGradient(colors: [state.glow(55, 0.26), .clear], center: UnitPoint(x: 1.05, y: 0.4), startRadius: 0, endRadius: r * 0.55)
        RadialGradient(colors: [state.glow(-50, 0.3), .clear], center: UnitPoint(x: 0.4, y: 1.1), startRadius: 0, endRadius: r * 0.6)
      }
    }
  }
}

/// On the right: the other person's picture in a one-to-one call, else how many are in the call.
private struct Trailing: View {
  let state: CallActivityAttributes.ContentState
  let size: CGFloat

  var body: some View {
    if let image = state.pictureImage {
      Image(uiImage: image)
        .resizable()
        .scaledToFill()
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1))
    } else {
      PeopleCount(count: state.count)
    }
  }
}

/// The mic (or deafened) state in a round badge.
private struct CallIcon: View {
  let state: CallActivityAttributes.ContentState
  let size: CGFloat

  var body: some View {
    ZStack {
      Circle().fill(state.micColor.opacity(0.22))
      Image(systemName: state.micIcon)
        .font(.system(size: size * 0.42, weight: .semibold))
        .foregroundStyle(state.micColor)
    }
    .frame(width: size, height: size)
  }
}

/// "Server · 12:34", or what's happening while it connects.
private struct Subtitle: View {
  let state: CallActivityAttributes.ContentState

  var body: some View {
    HStack(spacing: 4) {
      if let status = state.statusText {
        Text(status)
      } else {
        if !state.server.isEmpty {
          Text(state.server).lineLimit(1)
          Text("·")
        }
        Text(state.since, style: .timer)
          .monospacedDigit()
      }
    }
    .font(.subheadline)
    .foregroundStyle(muted)
  }
}

private struct PeopleCount: View {
  let count: Int

  var body: some View {
    HStack(spacing: 4) {
      Text("\(count)")
        .font(.system(size: 28, weight: .bold, design: .rounded))
        .monospacedDigit()
      Image(systemName: count == 1 ? "person.fill" : "person.2.fill")
        .font(.system(size: 14, weight: .semibold))
    }
    .foregroundStyle(.white)
  }
}

/// Mute, Deafen and Leave (iOS 17 runs them without opening the app; older iOS shows none).
private struct CallButtons: View {
  let state: CallActivityAttributes.ContentState

  /// Glass-like grey, or red while you're muted or deafened (as in the app's voice bar).
  func toggled(_ on: Bool) -> Color { on ? danger.opacity(0.35) : .white.opacity(state.frosted ? 0.12 : 0.09) }

  var body: some View {
    if #available(iOS 17.0, *) {
      HStack(spacing: 8) {
        Button(intent: CallToggleMicIntent()) {
          Label(state.micOn && !state.deafened ? "Mute" : "Unmute", systemImage: state.micOn && !state.deafened ? "mic.slash.fill" : "mic.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(toggled(!(state.micOn && !state.deafened)))
        .disabled(state.serverMuted && !state.deafened)
        Button(intent: CallToggleDeafenIntent()) {
          Label(state.deafened ? "Undeafen" : "Deafen", systemImage: state.deafened ? "speaker.wave.2.fill" : "speaker.slash.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(toggled(state.deafened))
        Button(intent: CallLeaveIntent()) {
          Label("Leave", systemImage: "phone.down.fill")
            .frame(maxWidth: .infinity)
        }
        .tint(danger)
      }
      .buttonStyle(.borderedProminent)
      .buttonBorderShape(.capsule)
      .font(.caption.weight(.semibold))
      .labelStyle(.titleAndIcon)
      .foregroundStyle(.white)
    }
  }
}

private extension UIColor {
  convenience init(argb: UInt32) {
    self.init(
      red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
  }
}

private extension Color {
  init(argb: UInt32) { self.init(uiColor: UIColor(argb: argb)) }
}

@available(iOS 17.0, *)
struct ReplayActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ReplayActivityAttributes.self) { context in
      HStack {
        Image(systemName: "gobackward").foregroundStyle(.green)
        VStack(alignment: .leading) {
          Text("Destinova").font(.headline)
          Text("Replay · \(context.state.seconds) s").font(.caption)
        }
        Spacer()
        Button(intent: SaveReplayIntent()) { Label("Save Replay", systemImage: "square.and.arrow.down") }
          .buttonStyle(.borderedProminent).tint(.green).foregroundStyle(.black)
      }.padding().activityBackgroundTint(panel).foregroundStyle(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Text("Destinova") }
        DynamicIslandExpandedRegion(.trailing) { Text("\(context.state.seconds)s") }
        DynamicIslandExpandedRegion(.bottom) {
          Button(intent: SaveReplayIntent()) { Label("Save Replay", systemImage: "gobackward") }
        }
      } compactLeading: { Image(systemName: "gobackward") }
        compactTrailing: { Text("\(context.state.seconds)s") }
        minimal: { Image(systemName: "gobackward") }
    }
  }
}

@available(iOS 18.0, *)
struct ReplayControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "com.destinovacall.app.saveReplay") {
      ControlWidgetButton(action: SaveReplayIntent()) {
        Label("Save Replay", systemImage: "gobackward")
      }
    }
    .displayName("Save Replay")
    .description("Save the last moments from an active Destinova replay buffer.")
  }
}
