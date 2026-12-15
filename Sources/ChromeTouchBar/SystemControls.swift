import AppKit
import AudioToolbox
import CoreAudio
import IOKit.hidsystem
import Shim

struct ControlState: Equatable {
    var brightness: Float
    var volume: Float
    var muted: Bool
    var keyboardBrightness: Float

    static let empty = ControlState(brightness: 0, volume: 0, muted: false, keyboardBrightness: 0)
}

enum MediaKey: Int32 {
    case previous = 18   // NX_KEYTYPE_PREVIOUS
    case playPause = 16  // NX_KEYTYPE_PLAY
    case next = 17       // NX_KEYTYPE_NEXT
}

/// 系统级的亮度 / 音量 / 键盘背光 / 媒体键。
///
/// 亮度与键盘背光直接用私有框架读写绝对值，避免合成亮度键在部分系统上
/// 「按下有效、松开无效」的怪问题；音量走 CoreAudio，静音走设备 mute 属性。
/// 媒体键仍然发 NX_SYSDEFINED，交还给系统决定当前播放器。
///
/// 连续快速点按时，硬件音量/亮度的回读可能滞后，所以命令发出后短时间内用
/// 命令值作为 UI 状态（`cached*`），避免第二次点击读到旧值而「原地踏步」。
enum SystemControls {
    /// 系统音量 / 亮度 / 背光都是 16 档。
    private static let stepCount: Float = 16

    // 没有硬件 mute 属性时的软件兜底（例如部分 USB / HDMI 设备）。
    private static var fallbackMuted = false
    private static var fallbackVolume: Float = 0.5

    // 命令后的短暂 UI 缓存。
    private static var cachedVolume: Float?
    private static var cachedVolumeDevice: AudioDeviceID?
    private static var cachedVolumeUntil = Date.distantPast

    private static var cachedMute: Bool?
    private static var cachedMuteDevice: AudioDeviceID?
    private static var cachedMuteUntil = Date.distantPast

    private static var cachedBrightness: Float?
    private static var cachedBrightnessUntil = Date.distantPast

    private static var cachedKeyboardBrightness: Float?
    private static var cachedKeyboardUntil = Date.distantPast

    private static let cacheDuration: TimeInterval = 0.8

    // MARK: 快照

    static func snapshot() -> ControlState {
        let now = Date()
        let device = defaultOutputDevice()

        let hardwareVolume = device.flatMap(readVolume) ?? 0
        let rawVolume: Float
        if let device,
           now < cachedVolumeUntil,
           cachedVolumeDevice == device,
           let cached = cachedVolume {
            rawVolume = cached
        } else {
            rawVolume = hardwareVolume
        }

        let muted: Bool
        if let device,
           now < cachedMuteUntil,
           cachedMuteDevice == device,
           let cached = cachedMute {
            muted = cached
        } else {
            muted = device.flatMap(readMute) ?? fallbackMuted
        }

        let brightness: Float
        if now < cachedBrightnessUntil, let cached = cachedBrightness {
            brightness = cached
        } else {
            brightness = max(0, OCTBGetDisplayBrightness())
        }

        let keyboard: Float
        if now < cachedKeyboardUntil, let cached = cachedKeyboardBrightness {
            keyboard = cached
        } else {
            keyboard = max(0, OCTBGetKeyboardBrightness())
        }

        return ControlState(brightness: min(1, brightness),
                            volume: muted ? 0 : min(1, rawVolume),
                            muted: muted,
                            keyboardBrightness: min(1, keyboard))
    }

    // MARK: 亮度

    static func adjustBrightness(up: Bool) {
        let now = Date()
        var current: Float?
        if now < cachedBrightnessUntil, let cached = cachedBrightness {
            current = cached
        } else {
            let hardware = OCTBGetDisplayBrightness()
            current = hardware >= 0 ? hardware : nil
        }

        if let current {
            let target = stepped(current, up: up)
            if OCTBSetDisplayBrightness(target) {
                cachedBrightness = target
                cachedBrightnessUntil = now.addingTimeInterval(cacheDuration)
                return
            }
        }
        // 私有框架不可用时退回系统亮度键。
        postNX(up ? NX_KEYTYPE_BRIGHTNESS_UP : NX_KEYTYPE_BRIGHTNESS_DOWN)
    }

    // MARK: 键盘背光

    static func adjustKeyboardBrightness(up: Bool) {
        let now = Date()
        var current: Float?
        if now < cachedKeyboardUntil, let cached = cachedKeyboardBrightness {
            current = cached
        } else {
            let hardware = OCTBGetKeyboardBrightness()
            current = hardware >= 0 ? hardware : nil
        }

        guard let current else {
            postNX(up ? NX_KEYTYPE_ILLUMINATION_UP : NX_KEYTYPE_ILLUMINATION_DOWN)
            return
        }
        let target = stepped(current, up: up)
        if OCTBSetKeyboardBrightness(target) {
            cachedKeyboardBrightness = target
            cachedKeyboardUntil = now.addingTimeInterval(cacheDuration)
        }
    }

    // MARK: 音量 / 静音

    static func adjustVolume(up: Bool) {
        guard let device = defaultOutputDevice() else { return }
        let now = Date()

        let base: Float
        if now < cachedVolumeUntil,
           cachedVolumeDevice == device,
           let cached = cachedVolume {
            base = cached
        } else {
            base = readVolume(device) ?? 0
        }

        // 从静音状态下按音量键，先解除静音再调一级。
        if readMute(device) == true || fallbackMuted {
            if setMute(device, false) {
                cacheMute(false, device: device, now: now)
            }
            fallbackMuted = false
        }

        let target = stepped(base, up: up)
        if setVolume(device, target) {
            cachedVolume = target
            cachedVolumeDevice = device
            cachedVolumeUntil = now.addingTimeInterval(cacheDuration)
        }
    }

    static func toggleMute() {
        guard let device = defaultOutputDevice() else { return }
        let now = Date()

        if let muted = readMute(device) {
            if setMute(device, !muted) {
                fallbackMuted = !muted
                cacheMute(!muted, device: device, now: now)
                return
            }
        }

        let current = readVolume(device) ?? fallbackVolume
        if fallbackMuted || current == 0 {
            let restored = max(stepValue, min(1, fallbackVolume))
            if setVolume(device, restored) {
                cachedVolume = restored
                cachedVolumeDevice = device
                cachedVolumeUntil = now.addingTimeInterval(cacheDuration)
            }
            fallbackMuted = false
            cacheMute(false, device: device, now: now)
        } else {
            fallbackVolume = max(stepValue, current)
            _ = setVolume(device, 0)
            fallbackMuted = true
            cacheMute(true, device: device, now: now)
        }
    }

    private static func cacheMute(_ muted: Bool, device: AudioDeviceID, now: Date) {
        cachedMute = muted
        cachedMuteDevice = device
        cachedMuteUntil = now.addingTimeInterval(cacheDuration)
    }

    // MARK: 媒体键

    static func media(_ key: MediaKey) {
        postNX(key.rawValue)
    }

    // MARK: 私有 API 可用性（日志 / 菜单诊断）

    static var hasDisplayBrightnessAPI: Bool { OCTBHasDisplayBrightnessAPI() }
    static var hasKeyboardBrightnessAPI: Bool { OCTBHasKeyboardBrightnessAPI() }

    // MARK: - 步进

    private static var stepValue: Float { 1 / stepCount }

    private static func stepped(_ value: Float, up: Bool) -> Float {
        let clamped = min(1, max(0, value))
        let index = Int((clamped * stepCount).rounded())
        let next = min(Int(stepCount), max(0, index + (up ? 1 : -1)))
        return Float(next) / stepCount
    }

    // MARK: - CoreAudio

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func volumeAddress(_ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private static func muteAddress(_ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private static func readVolume(_ device: AudioDeviceID) -> Float? {
        if let value = readFloat(device, volumeAddress(0)) { return value }
        let left = readFloat(device, volumeAddress(1))
        let right = readFloat(device, volumeAddress(2))
        switch (left, right) {
        case let (l?, r?): return max(l, r)
        case let (l?, nil): return l
        case let (nil, r?): return r
        default: return nil
        }
    }

    private static func setVolume(_ device: AudioDeviceID, _ value: Float) -> Bool {
        let clamped = min(1, max(0, value))
        if setFloat(device, volumeAddress(0), clamped) { return true }

        // 有些设备没有主音量，只能逐声道设置。
        var didSet = false
        for element in UInt32(1)...UInt32(2) {
            if setFloat(device, volumeAddress(element), clamped) { didSet = true }
        }
        return didSet
    }

    private static func readMute(_ device: AudioDeviceID) -> Bool? {
        if let value = readUInt32(device, muteAddress(0)) { return value != 0 }
        if let value = readUInt32(device, muteAddress(1)) { return value != 0 }
        return nil
    }

    private static func setMute(_ device: AudioDeviceID, _ muted: Bool) -> Bool {
        if setUInt32(device, muteAddress(0), muted ? 1 : 0) { return true }
        return setUInt32(device, muteAddress(1), muted ? 1 : 0)
    }

    private static func readFloat(_ device: AudioDeviceID,
                                  _ base: AudioObjectPropertyAddress) -> Float? {
        var address = base
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func readUInt32(_ device: AudioDeviceID,
                                   _ base: AudioObjectPropertyAddress) -> UInt32? {
        var address = base
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func setFloat(_ device: AudioDeviceID,
                                 _ base: AudioObjectPropertyAddress,
                                 _ value: Float) -> Bool {
        var address = base
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
              settable.boolValue else { return false }
        var mutable = value
        let status = AudioObjectSetPropertyData(device, &address, 0, nil,
                                                UInt32(MemoryLayout<Float32>.size), &mutable)
        return status == noErr
    }

    private static func setUInt32(_ device: AudioDeviceID,
                                  _ base: AudioObjectPropertyAddress,
                                  _ value: UInt32) -> Bool {
        var address = base
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
              settable.boolValue else { return false }
        var mutable = value
        let status = AudioObjectSetPropertyData(device, &address, 0, nil,
                                                UInt32(MemoryLayout<UInt32>.size), &mutable)
        return status == noErr
    }

    // MARK: - NX 媒体键

    /// 合成媒体键必须同时发按下和松开：只发 key down 时，Chrome（YouTube）
    /// 不会触发 Media Session 的 play/pause，必须补发 key up（0x0B00）。
    private static func postNX(_ key: Int32) {
        postNXEvent(key: key, isDown: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            postNXEvent(key: key, isDown: false)
        }
    }

    private static func postNXEvent(key: Int32, isDown: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: 0xa00)
        let state: Int32 = isDown ? 0x0A00 : 0x0B00
        guard let event = NSEvent.otherEvent(with: .systemDefined,
                                             location: .zero,
                                             modifierFlags: flags,
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: 0,
                                             context: nil,
                                             subtype: 8,
                                             data1: Int((key << 16) | state),
                                             data2: -1) else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }
}
