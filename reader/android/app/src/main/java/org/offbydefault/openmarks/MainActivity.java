package org.offbydefault.openmarks;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Bundle;
import android.util.AtomicFile;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.webkit.*;
import android.widget.Toast;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

// Only packaged HTML runs in this WebView. There is no network permission.
// Share intents are untrusted input, never commands or file paths.
public final class MainActivity extends Activity {
    private static final int LIMIT = 12 * 1024 * 1024, OPEN = 10, SAVE = 11;
    private static final String PAGE = "https://openmarks.invalid/editor";
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private WebView web;
    private AtomicFile cache;
    private State state;
    private int picker;
    private String outgoing;

    private static final class State {
        final LinkedHashMap<String,String> pending = new LinkedHashMap<>();
    }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE);
        state = (State) getLastNonConfigurationInstance();
        if (state == null) state = new State();
        cache = new AtomicFile(new File(getNoBackupFilesDir(), "Working.omedit"));
        web = new WebView(this);
        web.setOnApplyWindowInsetsListener((v,w) -> {
            Insets i = w.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            v.setPadding(i.left,i.top,i.right,i.bottom);
            return w;
        });
        setContentView(web);
        WebSettings s = web.getSettings();
        s.setAllowContentAccess(false);
        s.setAllowFileAccess(false);
        s.setBlockNetworkLoads(true);
        s.setJavaScriptEnabled(true);
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest req) { return true; }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest req) {
                return new WebResourceResponse("text/plain","UTF-8",new ByteArrayInputStream(new byte[0]));
            }
        });
        web.setWebChromeClient(new WebChromeClient());
        web.addJavascriptInterface(new Bridge(), "OpenMarksHost");
        try (InputStream in = getAssets().open("OpenMarks-Mobile.html")) {
            web.loadDataWithBaseURL(PAGE, read(in), "text/html","UTF-8", null);
        } catch (IOException e) { finish(); return; }
        if (saved == null) receive(getIntent());
        setIntent(new Intent());
    }
    @Override public Object onRetainNonConfigurationInstance() { return state; }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        receive(intent);
        web.evaluateJavascript("if(typeof refreshShares==='function')refreshShares()",null);
    }

    private void receive(Intent intent) {
        if (!Intent.ACTION_SEND.equals(intent.getAction()) || !"text/plain".equals(intent.getType())) return;
        try {
            CharSequence text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
            if (state.pending.size() >= 100) throw new IllegalArgumentException();
            String url = SharedLink.parse(text);
            state.pending.put(UUID.randomUUID().toString(),url);
            Toast.makeText(this,"Unlock and review Shared links. Unsaved shares stay in memory only.",Toast.LENGTH_LONG).show();
        } catch (RuntimeException e) {
            Toast.makeText(this,"Share one HTTP or HTTPS address and check inbox space.",Toast.LENGTH_LONG).show();
        }
    }
    @Override protected void onPause() {
        web.evaluateJavascript("if(typeof lock==='function')lock()",null);
        super.onPause();
    }
    @Override protected void onDestroy() {
        web.removeJavascriptInterface("OpenMarksHost");
        web.destroy();
        io.shutdown();
        super.onDestroy();
    }
    private static String read(InputStream in) throws IOException {
        if (in == null) throw new IOException();
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        byte[] block = new byte[65536];
        for (int len; (len = in.read(block)) != -1;) {
            if (buffer.size()+len > LIMIT) throw new IOException();
            buffer.write(block,0,len);
        }
        return buffer.toString("UTF-8");
    }
    private void reply(int id, Object data, String error) {
        String value = data == null ? "null" : data instanceof String ? JSONObject.quote((String)data) : data.toString();
        String js = "receiveMobile("+id+","+value+","+(error==null?"null":JSONObject.quote(error))+")";
        runOnUiThread(() -> { if (!isDestroyed() && !isFinishing()) web.evaluateJavascript(js,null); });
    }
    private void failure(int id) { reply(id,null,"Can’t access the selected file or save this copy."); }

    private final class Bridge {
        @JavascriptInterface public void request(int id, String op, String value) {
            if (value == null || value.length()>LIMIT || op == null) { failure(id); return; }
            runOnUiThread(() -> {
                if (isDestroyed() || isFinishing()) return;
                if ("visit".equals(op)) {
                    try {
                        if (!SharedLink.parse(value).equals(value)) throw new IllegalArgumentException();
                        startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(value)).addCategory(Intent.CATEGORY_BROWSABLE));
                        reply(id,true,null);
                    } catch (RuntimeException e) { reply(id,null,"Can’t open the browser."); }
                } else if ("open".equals(op) || "export".equals(op)) {
                    if (picker != 0) { failure(id); return; }
                    boolean save = "export".equals(op);
                    Intent intent = new Intent(save ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType(save ? "application/octet-stream" : "*/*");
                    if (save) intent.putExtra(Intent.EXTRA_TITLE,"OpenMarks.omedit");
                    picker = id;
                    outgoing = save ? value : null;
                    try { startActivityForResult(intent,save ? SAVE : OPEN); }
                    catch (RuntimeException e) { picker = 0; outgoing = null; failure(id); }
                } else if ("inbox".equals(op)) {
                    JSONArray list = new JSONArray();
                    for (Map.Entry<String,String> entry : state.pending.entrySet()) {
                        Map<String,String> link = new HashMap<>();
                        link.put("id",entry.getKey());
                        link.put("url",entry.getValue());
                        list.put(new JSONObject(link));
                    }
                    reply(id,list,null);
                } else if ("remove".equals(op)) {
                    state.pending.remove(value);
                    reply(id,true,null);
                } else io.execute(() -> {
                    try {
                        switch (op) {
                            case "forget": cache.delete(); reply(id,true,null); break;
                            case "resume":
                                if (!cache.getBaseFile().exists()) { reply(id,"",null); break; }
                                try (InputStream in = cache.openRead()) { reply(id,read(in),null); }
                                break;
                            case "remember":
                                FileOutputStream out = cache.startWrite();
                                try { out.write(value.getBytes(StandardCharsets.US_ASCII)); cache.finishWrite(out); }
                                catch (IOException e) { cache.failWrite(out); throw e; }
                                try (InputStream in = cache.openRead()) { reply(id,value.equals(read(in)),null); }
                                break;
                            default: failure(id);
                        }
                    } catch (Exception e) { failure(id); }
                });
            });
        }
    }

    @Override protected void onActivityResult(int code,int result,Intent data) {
        super.onActivityResult(code,result,data);
        if (picker==0 || (code!=OPEN && code!=SAVE)) return;
        int id = picker;
        String token = outgoing;
        picker = 0; outgoing = null;
        if (result!=RESULT_OK || data==null || data.getData()==null) { reply(id,null,null); return; }
        Uri uri = data.getData();
        if (!"content".equals(uri.getScheme())) { failure(id); return; }
        io.execute(() -> {
            try {
                if (code==OPEN) {
                    try (InputStream in = getContentResolver().openInputStream(uri)) { reply(id,read(in),null); }
                } else {
                    try (OutputStream out = getContentResolver().openOutputStream(uri,"wt")) {
                        if (out == null || token==null) throw new IOException();
                        out.write(token.getBytes(StandardCharsets.US_ASCII));
                    }
                    reply(id,true,null);
                }
            } catch (Exception e) { failure(id); }
        });
    }
}
