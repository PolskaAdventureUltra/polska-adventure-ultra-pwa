package pl.polskaadventureultra.app;

import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;

import com.getcapacitor.BridgeActivity;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

// „Otwórz za pomocą → PAU” i „Udostępnij → PAU” (GPX/TCX/FIT/KML/KMZ).
// Plik czytamy tutaj (content://), a strona odbiera go przez window.PauNativeFile.take()
// - przy starcie i po zdarzeniu „pau-native-file” (gdy aplikacja już działała).
public class MainActivity extends BridgeActivity {
    private static final int MAX_BYTES = 20 * 1024 * 1024;
    private volatile String pendingFile = null;

    @Override
    public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        WebView webView = getBridge().getWebView();
        webView.addJavascriptInterface(new FileBridge(), "PauNativeFile");
        handleFileIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleFileIntent(intent);
    }

    private void handleFileIntent(Intent intent) {
        if (intent == null) return;
        String action = intent.getAction();
        Uri uri = null;
        if (Intent.ACTION_VIEW.equals(action)) {
            uri = intent.getData();
        } else if (Intent.ACTION_SEND.equals(action)) {
            uri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
        }
        if (uri == null) return;
        final Uri fileUri = uri;
        final String mime = intent.getType();
        new Thread(() -> {
            String json;
            try {
                json = readFile(fileUri, mime);
            } catch (Exception e) {
                json = "{\"error\":\"read\"}";
            }
            pendingFile = json;
            runOnUiThread(() -> getBridge().getWebView().evaluateJavascript(
                "window.dispatchEvent(new Event('pau-native-file'))", null));
        }).start();
    }

    private String readFile(Uri uri, String mime) throws Exception {
        String name = null;
        try (Cursor c = getContentResolver().query(uri, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null)) {
            if (c != null && c.moveToFirst()) name = c.getString(0);
        } catch (Exception ignored) {
            // nie każdy dostawca podaje nazwę
        }
        if (name == null) name = uri.getLastPathSegment();
        JSONObject out = new JSONObject();
        out.put("name", name != null ? name : "plik");
        out.put("mime", mime != null ? mime : "");
        try (InputStream in = getContentResolver().openInputStream(uri)) {
            if (in == null) throw new Exception("no stream");
            ByteArrayOutputStream buf = new ByteArrayOutputStream();
            byte[] chunk = new byte[65536];
            int n;
            while ((n = in.read(chunk)) != -1) {
                buf.write(chunk, 0, n);
                if (buf.size() > MAX_BYTES) {
                    out.put("error", "too_big");
                    return out.toString();
                }
            }
            out.put("data", Base64.encodeToString(buf.toByteArray(), Base64.NO_WRAP));
        }
        return out.toString();
    }

    private class FileBridge {
        // Zwraca JSON {name, mime, data(base64)} albo {error}; plik oddajemy tylko raz.
        @JavascriptInterface
        public String take() {
            String f = pendingFile;
            pendingFile = null;
            return f;
        }
    }
}
