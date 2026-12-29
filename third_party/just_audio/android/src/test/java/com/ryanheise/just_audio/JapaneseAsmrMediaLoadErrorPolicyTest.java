package com.ryanheise.just_audio;

import static org.junit.Assert.assertEquals;

import androidx.media3.common.C;
import androidx.media3.exoplayer.source.MediaLoadData;
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo;
import com.asmrclient.mediahttp.JapaneseAsmrVerificationException;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.util.concurrent.ExecutionException;
import org.junit.Test;

public class JapaneseAsmrMediaLoadErrorPolicyTest {
    private final JapaneseAsmrMediaLoadErrorPolicy policy =
            new JapaneseAsmrMediaLoadErrorPolicy();

    @Test
    public void doesNotRetryProgressiveLoadAfterVerificationEnds() {
        IOException error = new IOException(new ExecutionException(
                new JapaneseAsmrVerificationException("Verification cancelled")));

        assertEquals(C.TIME_UNSET, policy.getRetryDelayMsFor(loadError(error)));
    }

    @Test
    public void keepsNormalProgressiveNetworkRetries() {
        assertEquals(1_000L, policy.getRetryDelayMsFor(loadError(new SocketTimeoutException())));
    }

    private static LoadErrorInfo loadError(IOException error) {
        return new LoadErrorInfo(null, new MediaLoadData(C.DATA_TYPE_MEDIA), error, 2);
    }
}
