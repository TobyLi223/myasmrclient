package com.ryanheise.just_audio;

import static org.junit.Assert.assertEquals;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor.AudioFormat;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.junit.Test;

public class ChannelMatrixAudioProcessorTest {
    @Test
    public void passesThroughWhenThePreviousOutputBufferIsReusedAsInput() throws Exception {
        ChannelMatrixAudioProcessor processor = new ChannelMatrixAudioProcessor();
        processor.configure(new AudioFormat(48000, 2, C.ENCODING_PCM_16BIT));
        processor.flush();

        ByteBuffer input = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder());
        input.putShort((short) 1200);
        input.putShort((short) -2300);
        input.flip();

        processor.queueInput(input);
        ByteBuffer firstOutput = processor.getOutput();
        assertEquals(4, firstOutput.remaining());

        // Media3 may feed the processor's reusable output buffer back as input.
        processor.queueInput(firstOutput);

        ByteBuffer secondOutput = processor.getOutput().order(ByteOrder.nativeOrder());
        assertEquals(4, secondOutput.remaining());
        assertEquals(1200, secondOutput.getShort());
        assertEquals(-2300, secondOutput.getShort());
    }

    @Test
    public void transformsWhenThePreviousOutputBufferIsReusedAsInput() throws Exception {
        ChannelMatrixAudioProcessor processor = new ChannelMatrixAudioProcessor();
        processor.configure(new AudioFormat(48000, 2, C.ENCODING_PCM_16BIT));
        processor.flush();
        processor.setReverseChannels(true);
        processor.setMergeChannels(true);

        ByteBuffer input = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder());
        input.putShort((short) 1200);
        input.putShort((short) -2300);
        input.flip();

        processor.queueInput(input);
        ByteBuffer firstOutput = processor.getOutput();
        assertEquals(4, firstOutput.remaining());
        assertEquals(-550, firstOutput.getShort());
        assertEquals(-550, firstOutput.getShort());
        firstOutput.position(0);

        processor.queueInput(firstOutput);

        ByteBuffer secondOutput = processor.getOutput().order(ByteOrder.nativeOrder());
        assertEquals(4, secondOutput.remaining());
        assertEquals(-550, secondOutput.getShort());
        assertEquals(-550, secondOutput.getShort());
    }
}
