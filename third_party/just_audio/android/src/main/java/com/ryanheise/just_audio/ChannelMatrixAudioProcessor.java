package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import androidx.media3.common.audio.AudioProcessor.AudioFormat;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Applies the two channel operations used by the app settings.
 *
 * <p>The output format stays stereo (or otherwise keeps the input channel count)
 * so that toggling the settings does not require rebuilding the player. "Merge"
 * writes the same L/R average to both channels, which is the usual mono
 * compatibility behaviour for a stereo output device.
 */
final class ChannelMatrixAudioProcessor extends BaseAudioProcessor {
    private volatile boolean reverseChannels;
    private volatile boolean mergeChannels;

    void setReverseChannels(boolean enabled) {
        reverseChannels = enabled;
    }

    void setMergeChannels(boolean enabled) {
        mergeChannels = enabled;
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat inputAudioFormat) {
        if (inputAudioFormat.channelCount < 2
                || !isSupportedEncoding(inputAudioFormat.encoding)) {
            return AudioFormat.NOT_SET;
        }
        return inputAudioFormat;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        final int encoding = inputAudioFormat.encoding;
        final int channelCount = inputAudioFormat.channelCount;
        final int frameSize = inputAudioFormat.bytesPerFrame;
        final int inputBytes = inputBuffer.remaining();
        final int initialPosition = inputBuffer.position();
        final int initialLimit = inputBuffer.limit();
        final ByteBuffer source = inputBuffer.duplicate().order(ByteOrder.nativeOrder());
        final int frameCount = frameSize > 0 ? inputBytes / frameSize : 0;
        final boolean reverse = reverseChannels;
        final boolean merge = mergeChannels;
        final ByteBuffer output = replaceOutputBuffer(inputBytes)
                .order(ByteOrder.nativeOrder());

        if ((!reverse && !merge)
                || frameSize <= 0
                || inputBytes % frameSize != 0
                || !isSupportedEncoding(encoding)) {
            if (output == inputBuffer) {
                // BaseAudioProcessor reuses its output buffer. When that same
                // buffer is submitted again, preserve the input range in place
                // instead of calling ByteBuffer.put with itself.
                output.position(initialPosition);
                output.limit(initialLimit);
                return;
            }
            output.put(inputBuffer);
            output.flip();
            return;
        }

        try {
            for (int frame = 0; frame < frameCount; frame++) {
                final double[] samples = new double[channelCount];
                for (int channel = 0; channel < channelCount; channel++) {
                    samples[channel] = readSample(source, encoding);
                }
                if (reverse) {
                    final double left = samples[0];
                    samples[0] = samples[1];
                    samples[1] = left;
                }
                if (merge) {
                    final double mixed = (samples[0] + samples[1]) / 2.0;
                    samples[0] = mixed;
                    samples[1] = mixed;
                }
                for (double sample : samples) {
                    writeSample(output, encoding, sample);
                }
            }
        } catch (RuntimeException processingError) {
            // A malformed or device-specific PCM frame must not stop playback.
            // Preserve this buffer unchanged and let ExoPlayer continue.
            output.clear();
            source.position(initialPosition);
            output.put(source);
        }
        if (output != inputBuffer) {
            inputBuffer.position(inputBuffer.limit());
        }
        output.flip();
    }

    private static boolean isSupportedEncoding(int encoding) {
        return encoding == C.ENCODING_PCM_16BIT
                || encoding == C.ENCODING_PCM_FLOAT
                || encoding == C.ENCODING_PCM_24BIT
                || encoding == C.ENCODING_PCM_32BIT;
    }

    private static double readSample(ByteBuffer source, int encoding) {
        switch (encoding) {
            case C.ENCODING_PCM_16BIT:
                return source.getShort();
            case C.ENCODING_PCM_24BIT:
                int value24 = (source.get() & 0xff)
                        | ((source.get() & 0xff) << 8)
                        | ((source.get() & 0xff) << 16);
                if ((value24 & 0x00800000) != 0) {
                    value24 |= 0xff000000;
                }
                return value24;
            case C.ENCODING_PCM_32BIT:
                return source.getInt();
            case C.ENCODING_PCM_FLOAT:
                return source.getFloat();
            default:
                throw new IllegalArgumentException("Unsupported PCM encoding: " + encoding);
        }
    }

    private static void writeSample(ByteBuffer output, int encoding, double sample) {
        switch (encoding) {
            case C.ENCODING_PCM_16BIT:
                output.putShort((short) clamp(Math.round(sample), Short.MIN_VALUE, Short.MAX_VALUE));
                return;
            case C.ENCODING_PCM_24BIT:
                int value24 = (int) clamp(Math.round(sample), -8388608L, 8388607L);
                output.put((byte) value24);
                output.put((byte) (value24 >> 8));
                output.put((byte) (value24 >> 16));
                return;
            case C.ENCODING_PCM_32BIT:
                output.putInt((int) clamp(Math.round(sample), Integer.MIN_VALUE, Integer.MAX_VALUE));
                return;
            case C.ENCODING_PCM_FLOAT:
                output.putFloat((float) Math.max(-1.0, Math.min(1.0, sample)));
                return;
            default:
                throw new IllegalArgumentException("Unsupported PCM encoding: " + encoding);
        }
    }

    private static long clamp(long value, long min, long max) {
        return Math.max(min, Math.min(max, value));
    }
}
