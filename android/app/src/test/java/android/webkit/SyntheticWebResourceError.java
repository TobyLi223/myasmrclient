package android.webkit;

// The framework's package-private constructor requires a same-package test fixture.
public final class SyntheticWebResourceError extends WebResourceError {
    @Override
    public CharSequence getDescription() {
        return "Synthetic connection error";
    }

    @Override
    public int getErrorCode() {
        return WebViewClient.ERROR_CONNECT;
    }
}
