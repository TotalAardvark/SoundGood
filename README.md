# SoundGood

A tiny native Swift macOS utility for fast audio enhancement and video file size reduction—built with zero external dependencies and designed for instant audio and size optimization of video files.

## Why SoundGood?

Enhancing audio and shrinking video file sizes from phones or cameras is way too many steps. For me it means bouncing between NLEs, audio editors, sitting through loading screens, and dozens of clicks every time. Yeah, I have a DAW and Handbrake and DaVinci Resolve, but none of them do all of the things I want in one place: an EQ, a compressor, a limiter, make the audio nice and crispy, and reduce the video bitrate for archiving if it's not for professional work.

SoundGood was built to turn that entire routine into a fast, one-step pass for everyday footage. Drag your video in, your saved settings are remembered, press export. Once you have your settings dialed in, it can also automatically overwrite the original file to save on file system management.

## Key Features

- **Native & Lightweight (~3.5 MB):** Written in Swift with zero external dependencies. Powered entirely by Apple's built-in frameworks:
  - **AVAudioEngine & AudioToolbox:** Real-time signal graph with native AudioUnits (Apple's `DynamicsProcessor`, `PeakLimiter`, and 5-band `AVAudioUnitEQ`).
  - **Accelerate (vDSP):** High-performance, hardware-accelerated audio analysis for RMS, peak metering, and waveform rendering.
  - **AVFoundation:** Efficient video decode, custom audio track remuxing, and hardware-accelerated H.264/HEVC transcoding.
- **Audio Enhancement Chain:** Shape and maximize dialogue or ambient sound with EQ, light compression, and a limiter.
- **Video Size Reduction:** Shrink archive footage significantly when full production bitrates aren't needed.
- **Persistent Settings:** Remembers your preferred audio and video configuration between sessions so you don't have to reconfigure everything repeatedly.
- **Three-Click Workflow:** Once your settings are dialed in, processing a clip takes three steps:
  1. **Drag** your video into SoundGood.
  2. Click **Export**.
  3. **Confirm** and DONE.

## Requirements

- macOS (Apple Silicon / Universal Swift build)
- No external libraries or runtime dependencies required

## Getting Started

1. An app bundle is provided under releases OR
2. Compile and run **SoundGood**.
3. Drag in a video, configure your preferred EQ, compression, limiter, and video size settings once.
4. Hit **Export**, and confirm.

## Areas of Improvement

1. I might tweak the macro knobs a bit to be more usable, but you can customize your settings on an AU-by-AU basis anyways.
2. "Low" video size and "Lower" video size work well; "Lowest" I'm still experimenting with how low we can go while still keeping watchable video.
