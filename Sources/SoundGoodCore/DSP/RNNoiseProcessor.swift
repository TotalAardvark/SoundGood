import AudioToolbox
import AVFoundation
import Accelerate
import CRNNoise
import Foundation

// MARK: - RNNoise Single Channel Processor

public final class RNNoiseChannelProcessor {
    public static let frameSize: Int = 480
    private static let scaleFactor: Float = 32767.0
    private static let invScaleFactor: Float = 1.0 / 32767.0

    private var st: OpaquePointer?
    private var inputFifo = [Float]()
    private var dryFifo = [Float]()
    private var outputFifo = [Float]()

    private var inFrame = [Float](repeating: 0, count: frameSize)
    private var outFrame = [Float](repeating: 0, count: frameSize)

    public private(set) var latestVAD: Float = 0.0

    public init() {
        st = rnnoise_create()
    }

    deinit {
        if let st {
            rnnoise_destroy(st)
        }
    }

    public func reset() {
        if let st {
            rnnoise_destroy(st)
        }
        st = rnnoise_create()
        inputFifo.removeAll(keepingCapacity: true)
        dryFifo.removeAll(keepingCapacity: true)
        outputFifo.removeAll(keepingCapacity: true)
        latestVAD = 0.0
    }

    public func process(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        count: Int,
        isBypassed: Bool,
        wetDryMix: Float,
        maxAttenuationDB: Float,
        vadThreshold: Float,
        outputGainDB: Float,
        overrideVAD: Float? = nil
    ) {
        if isBypassed {
            output.update(from: input, count: count)
            return
        }

        // Append incoming samples to both input (to be denoised) and dry (for phase-aligned mixing)
        inputFifo.append(contentsOf: UnsafeBufferPointer(start: input, count: count))
        dryFifo.append(contentsOf: UnsafeBufferPointer(start: input, count: count))

        let minGainLinear: Float = maxAttenuationDB <= -40.0 ? 0.0 : pow(10.0, maxAttenuationDB / 20.0)
        let outGainLinear: Float = pow(10.0, outputGainDB / 20.0)

        // Process in 480-sample blocks while we have enough data
        while inputFifo.count >= Self.frameSize && dryFifo.count >= Self.frameSize {
            for i in 0..<Self.frameSize {
                inFrame[i] = inputFifo[i] * Self.scaleFactor
            }
            inputFifo.removeFirst(Self.frameSize)

            var frameVAD: Float = 0.0
            if let st {
                frameVAD = rnnoise_process_frame(st, &outFrame, inFrame)
            } else {
                outFrame = inFrame
            }
            latestVAD = frameVAD

            let effectiveVAD = overrideVAD ?? frameVAD

            // Soft downward expansion if speech confidence is below threshold
            let vadGateFactor: Float
            if vadThreshold > 0.01 && effectiveVAD < vadThreshold {
                let ratio = effectiveVAD / vadThreshold
                vadGateFactor = 0.25 + 0.75 * (ratio * ratio)
            } else {
                vadGateFactor = 1.0
            }

            for i in 0..<Self.frameSize {
                let dry = dryFifo[i]
                let rawWet = (outFrame[i] * Self.invScaleFactor) * vadGateFactor

                // Noise floor clamp (max attenuation)
                let clampedWet: Float
                if minGainLinear > 0.0 {
                    clampedWet = (rawWet + minGainLinear * dry) / (1.0 + minGainLinear)
                } else {
                    clampedWet = rawWet
                }

                // Phase-aligned Wet/Dry mix
                let mixed = (1.0 - wetDryMix) * dry + wetDryMix * clampedWet
                outputFifo.append(mixed * outGainLinear)
            }
            dryFifo.removeFirst(Self.frameSize)
        }

        // Deliver requested samples from output FIFO
        if outputFifo.count >= count {
            for i in 0..<count {
                output[i] = outputFifo[i]
            }
            outputFifo.removeFirst(count)
        } else {
            // Underflow fallback (startup priming): output what we have, fill rest with dry input
            let available = outputFifo.count
            for i in 0..<available {
                output[i] = outputFifo[i]
            }
            outputFifo.removeAll(keepingCapacity: true)
            for i in available..<count {
                output[i] = input[i]
            }
        }
    }
}

// MARK: - RNNoise Stereo Processor

public final class RNNoiseStereoProcessor {
    public let leftChannel = RNNoiseChannelProcessor()
    public let rightChannel = RNNoiseChannelProcessor()

    public private(set) var latestVAD: Float = 0.0

    public init() {}

    public func reset() {
        leftChannel.reset()
        rightChannel.reset()
        latestVAD = 0.0
    }

    public func process(
        leftInput: UnsafePointer<Float>,
        leftOutput: UnsafeMutablePointer<Float>,
        rightInput: UnsafePointer<Float>?,
        rightOutput: UnsafeMutablePointer<Float>?,
        count: Int,
        isBypassed: Bool,
        wetDryMix: Float,
        maxAttenuationDB: Float,
        vadThreshold: Float,
        outputGainDB: Float,
        stereoLinked: Bool
    ) {
        if isBypassed {
            leftOutput.update(from: leftInput, count: count)
            if let rightInput, let rightOutput {
                rightOutput.update(from: rightInput, count: count)
            }
            latestVAD = 0.0
            return
        }

        let linkVAD: Float? = stereoLinked ? max(leftChannel.latestVAD, rightChannel.latestVAD) : nil

        leftChannel.process(
            input: leftInput,
            output: leftOutput,
            count: count,
            isBypassed: false,
            wetDryMix: wetDryMix,
            maxAttenuationDB: maxAttenuationDB,
            vadThreshold: vadThreshold,
            outputGainDB: outputGainDB,
            overrideVAD: linkVAD
        )

        if let rightInput, let rightOutput {
            rightChannel.process(
                input: rightInput,
                output: rightOutput,
                count: count,
                isBypassed: false,
                wetDryMix: wetDryMix,
                maxAttenuationDB: maxAttenuationDB,
                vadThreshold: vadThreshold,
                outputGainDB: outputGainDB,
                overrideVAD: linkVAD
            )
            latestVAD = max(leftChannel.latestVAD, rightChannel.latestVAD)
        } else {
            latestVAD = leftChannel.latestVAD
        }
    }
}

// MARK: - Custom AUAudioUnit Subclass for RNNoise

public final class RNNoiseAudioUnit: AUAudioUnit {
    public static let componentSubType: OSType = 0x726e6e73 // "rnns"
    public static let componentManufacturer: OSType = 0x534e4744 // "SNGD"

    public static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: componentSubType,
        componentManufacturer: componentManufacturer,
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static var isRegistered = false
    public static func registerSubclassIfNeeded() {
        guard !isRegistered else { return }
        AUAudioUnit.registerSubclass(
            RNNoiseAudioUnit.self,
            as: componentDescription,
            name: "RNNoise Neural Denoiser",
            version: 1
        )
        isRegistered = true
    }

    public struct Parameters: Sendable {
        public var isBypassed: Bool = false
        public var wetDryMix: Float = 0.85
        public var maxAttenuationDB: Float = -24.0
        public var vadThreshold: Float = 0.15
        public var outputGainDB: Float = 0.0
        public var stereoLinked: Bool = true

        public init(
            isBypassed: Bool = false,
            wetDryMix: Float = 0.85,
            maxAttenuationDB: Float = -24.0,
            vadThreshold: Float = 0.15,
            outputGainDB: Float = 0.0,
            stereoLinked: Bool = true
        ) {
            self.isBypassed = isBypassed
            self.wetDryMix = wetDryMix
            self.maxAttenuationDB = maxAttenuationDB
            self.vadThreshold = vadThreshold
            self.outputGainDB = outputGainDB
            self.stereoLinked = stereoLinked
        }
    }

    private let paramLock = os_unfair_lock_t.allocate(capacity: 1)
    private var currentParams = Parameters()
    private let dsp = RNNoiseStereoProcessor()

    private var inputBusArray: AUAudioUnitBusArray!
    private var outputBusArray: AUAudioUnitBusArray!
    private var inBus: AUAudioUnitBus!
    private var outBus: AUAudioUnitBus!

    public var vadActivity: Float {
        dsp.latestVAD
    }

    public func updateParameters(_ newParams: Parameters) {
        os_unfair_lock_lock(paramLock)
        currentParams = newParams
        os_unfair_lock_unlock(paramLock)
    }

    override public init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        paramLock.initialize(to: os_unfair_lock())
        try super.init(componentDescription: componentDescription, options: options)

        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        inBus = try AUAudioUnitBus(format: format)
        outBus = try AUAudioUnitBus(format: format)
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inBus])
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outBus])
    }

    deinit {
        paramLock.deallocate()
    }

    override public var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override public var outputBusses: AUAudioUnitBusArray { outputBusArray }

    override public func allocateRenderResources() throws {
        try super.allocateRenderResources()
        dsp.reset()
    }

    override public func deallocateRenderResources() {
        dsp.reset()
        super.deallocateRenderResources()
    }

    override public var internalRenderBlock: AUInternalRenderBlock {
        let localDSP = self.dsp
        let lock = self.paramLock

        return { [weak self] actionFlags, timestamp, frameCount, outputBusNumber, outputData, realtimeEventListHead, pullInputBlock in
            guard let pullInputBlock else { return kAudioUnitErr_NoConnection }

            var pullFlags: AudioUnitRenderActionFlags = []
            let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData)
            guard pullStatus == noErr else { return pullStatus }

            guard let self else { return noErr }

            os_unfair_lock_lock(lock)
            let params = self.currentParams
            os_unfair_lock_unlock(lock)

            if params.isBypassed {
                return noErr
            }

            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            guard !abl.isEmpty else { return noErr }

            guard let leftBuf = abl[0].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let rightBuf = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil

            localDSP.process(
                leftInput: leftBuf,
                leftOutput: leftBuf,
                rightInput: rightBuf,
                rightOutput: rightBuf,
                count: Int(frameCount),
                isBypassed: false,
                wetDryMix: params.wetDryMix,
                maxAttenuationDB: params.maxAttenuationDB,
                vadThreshold: params.vadThreshold,
                outputGainDB: params.outputGainDB,
                stereoLinked: params.stereoLinked
            )

            return noErr
        }
    }
}
