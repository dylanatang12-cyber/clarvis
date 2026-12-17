// Pins Clarvis's listener to the real microphone (so a virtual input like BlackHole doesn't deafen it).
import AVFoundation
import CoreAudio

// MARK: - Pin the listener to the real microphone

/// CoreAudio device id for a device whose name contains `name` and has input (or output) channels.
func audioDevice(named name: String, input: Bool) -> AudioDeviceID? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return nil }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return nil }
    for id in ids {
        var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cf: Unmanaged<CFString>?
        var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &sz, &cf) == noErr,
              let n = cf?.takeRetainedValue() as String?, n.localizedCaseInsensitiveContains(name) else { continue }
        var chAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
                                                mElement: kAudioObjectPropertyElementMain)
        var chSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &chAddr, 0, nil, &chSize) == noErr, chSize > 0 else { continue }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(chSize), alignment: 16)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(id, &chAddr, 0, nil, &chSize, list) == noErr else { continue }
        let abl = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
        if abl.reduce(0, { $0 + Int($1.mNumberChannels) }) > 0 { return id }
    }
    return nil
}

/// So Clarvis keeps hearing you even when the Mac's input is set to BlackHole for Roblox.
func pinInput(_ engine: AVAudioEngine) {
    let want = loadConfig().micDevice ?? "MacBook Pro Microphone"
    guard var id = audioDevice(named: want, input: true), let unit = engine.inputNode.audioUnit else {
        log("mic: using system default input"); return
    }
    let err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                   &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    log(err == noErr ? "mic: pinned to \(want)" : "mic: couldn't pin \(want) (\(err))")
}

