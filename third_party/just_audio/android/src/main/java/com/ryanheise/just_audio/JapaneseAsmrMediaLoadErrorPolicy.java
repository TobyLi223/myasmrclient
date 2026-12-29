package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy;
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo;
import com.asmrclient.mediahttp.JapaneseAsmrVerificationException;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.Set;

/**
 * Stops Media3 after the interactive Japanese ASMR verification flow ends.
 *
 * A cancelled or unsuccessful verification is a terminal result for the current
 * media load. Retrying it here would immediately re-open the same challenge.
 */
class JapaneseAsmrMediaLoadErrorPolicy extends DefaultLoadErrorHandlingPolicy {
    @Override
    public long getRetryDelayMsFor(LoadErrorInfo loadErrorInfo) {
        Set<Throwable> causes = Collections.newSetFromMap(new IdentityHashMap<>());
        for (Throwable cause = loadErrorInfo.exception;
                cause != null && causes.add(cause);
                cause = cause.getCause()) {
            if (cause instanceof JapaneseAsmrVerificationException) {
                return C.TIME_UNSET;
            }
        }
        return super.getRetryDelayMsFor(loadErrorInfo);
    }
}
