# Computer vision extension point (M6)

Add independent FrameConsumers with their own bounded mailboxes and processing frequencies. Consume original camera CVPixelBuffers, never decoded MJPEG. Preserve presentation time for future crossing interpolation/lap timing. Start with four vehicles; do not encode a four-car limit into frame distribution. Vision/Core ML integration, tracking and scoring are future work.
