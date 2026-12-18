package art.calcifer.legion;

import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.KeyFactory;
import java.security.Signature;
import java.security.spec.RSAPublicKeySpec;
import java.math.BigInteger;
import java.util.Objects;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public final class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "legion/device";
    private static final String KEY_ALIAS = "legion.vault.1";
    private static final int IMPORT_REQUEST = 12100;
    private static final int EXPORT_REQUEST = 12101;
    private static final int MAX_IMPORT = 131072;
    private static final int IV_BYTES = 12;
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private MethodChannel channel;
    private MethodChannel.Result pickerResult;
    private String pendingExport;

    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), CHANNEL);
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "openChatGptPage": {
                    String target = call.argument("url");
                    Uri page = target == null ? null : Uri.parse(target);
                    if (page == null || !"https".equals(page.getScheme()) || page.getUserInfo() != null
                            || page.getPort() != -1 ||
                            !(("auth.openai.com".equals(page.getHost()) &&
                                    "/api/accounts/authorize".equals(page.getPath())) ||
                              ("chatgpt.com".equals(page.getHost()) &&
                                    ("/settings/usage".equals(page.getPath()) || "/settings/security".equals(page.getPath()))))) {
                        result.error("link", "Недопустимый адрес входа.", null);
                        return;
                    }
                    try {
                        startActivity(new Intent(Intent.ACTION_VIEW, page).addCategory(Intent.CATEGORY_BROWSABLE));
                        result.success(true);
                    } catch (RuntimeException e) {
                        result.error("link", "Не удалось открыть браузер Android.", null);
                    }
                    return;
                }
                case "verifyChatGptSignature": {
                    background(result, () -> {
                        int flags = Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP;
                        BigInteger modulus = new BigInteger(1, Base64.decode((String) call.argument("n"), flags));
                        BigInteger exponent = new BigInteger(1, Base64.decode((String) call.argument("e"), flags));
                        if (modulus.bitLength() < 2048 || modulus.bitLength() > 8192
                                || exponent.signum() <= 0 || exponent.bitLength() > 32) return false;
                        Signature verify = Signature.getInstance("SHA256withRSA");
                        verify.initVerify(KeyFactory.getInstance("RSA").generatePublic(new RSAPublicKeySpec(modulus, exponent)));
                        verify.update(((String) call.argument("data")).getBytes(StandardCharsets.US_ASCII));
                        return verify.verify(Base64.decode((String) call.argument("signature"), flags));
                    }, "Не удалось проверить подпись OpenAI.");
                    return;
                }
                case "getKey":
                case "setKey": {
                    Object idArg = call.argument("id");
                    Object keyArg = call.argument("key");
                    if (!(idArg instanceof String) || ((String) idArg).isEmpty()
                            || ((String) idArg).length() > 200) {
                        result.error("argument", "Некорректный идентификатор агента.", null);
                        return;
                    }
                    String id = (String) idArg;
                    if (call.method.equals("getKey")) {
                        background(result, () -> readKey(id), "Не удалось прочитать защищённое хранилище.");
                    } else if (keyArg instanceof String && ((String) keyArg).length() <= (id.equals("legion.chatgpt.v1") ? 131072 : 8192)) {
                        background(result, () -> {
                            writeKey(id, (String) keyArg);
                            return true;
                        }, "Не удалось обновить защищённое хранилище.");
                    } else {
                        result.error("argument", "Некорректный ключ.", null);
                    }
                    return;
                }
                case "importText": {
                    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("*/*"); // Some Android providers expose Markdown as octet-stream.
                    picker(intent, IMPORT_REQUEST, result, null);
                    return;
                }
                case "exportText": {
                    Object text = call.argument("text");
                    Object title = call.argument("name");
                    if (!(text instanceof String) || !(title instanceof String)) {
                        result.error("argument", "Не передано имя или содержимое файла.", null);
                        return;
                    }
                    Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("text/plain");
                    intent.putExtra(Intent.EXTRA_TITLE, (String) title);
                    picker(intent, EXPORT_REQUEST, result, (String) text);
                    return;
                }
                default: result.notImplemented();
            }
        });
    }

    private void picker(Intent intent, int request, MethodChannel.Result result, String export) {
        if (pickerResult != null) {
            result.error("picker_busy", "Сначала закрой открытое окно выбора файла.", null);
            return;
        }
        try {
            pickerResult = result;
            pendingExport = export;
            startActivityForResult(intent, request);
        } catch (RuntimeException e) {
            pickerResult = null;
            pendingExport = null;
            result.error("picker", "Не удалось открыть выбор файлов Android.", null);
        }
    }

    @Override protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != IMPORT_REQUEST && requestCode != EXPORT_REQUEST) return;
        MethodChannel.Result result = pickerResult;
        String export = pendingExport;
        pickerResult = null;
        pendingExport = null;
        if (result == null) return;
        Uri uri = data == null ? null : data.getData();
        if (resultCode != RESULT_OK || uri == null) {
            result.success(requestCode == EXPORT_REQUEST ? false : null);
            return;
        }
        if (requestCode == IMPORT_REQUEST) {
            background(result, () -> importText(uri),
                    "Нужен текстовый файл в UTF‑8 (TXT или Markdown, до 128 КБ).");
        } else {
            background(result, () -> {
                try (OutputStream out = Objects.requireNonNull(
                        getContentResolver().openOutputStream(uri, "wt"))) {
                    out.write(Objects.requireNonNull(export).getBytes(StandardCharsets.UTF_8));
                }
                return true;
            }, "Не удалось сохранить файл.");
        }
    }

    private String importText(Uri uri) throws IOException {
        try (InputStream input = Objects.requireNonNull(getContentResolver().openInputStream(uri));
             ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[8192];
            int n;
            while ((n = input.read(buf)) != -1) {
                if (out.size() + n > MAX_IMPORT) throw new IOException("Too large");
                out.write(buf, 0, n);
            }
            String text = StandardCharsets.UTF_8.newDecoder()
                    .decode(ByteBuffer.wrap(out.toByteArray())).toString();
            if (text.chars().anyMatch(c -> c < 32 && c != '\n' && c != '\r' && c != '\t')) {
                throw new IOException("Not plain text");
            }
            return text.startsWith("\uFEFF") ? text.substring(1) : text;
        }
    }

    private SharedPreferences vault() {
        return getSharedPreferences("legion_vault_encrypted", MODE_PRIVATE);
    }

    private SecretKey vaultKey(boolean create) throws Exception {
        KeyStore keystore = KeyStore.getInstance("AndroidKeyStore");
        keystore.load(null);
        SecretKey existing = (SecretKey) keystore.getKey(KEY_ALIAS, null);
        if (existing != null || !create) return existing;
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return generator.generateKey();
    }

    private void writeKey(String id, String key) throws Exception {
        if (key.isEmpty()) {
            if (!vault().edit().remove(id).commit()) throw new IOException("Delete failed");
            return;
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, vaultKey(true));
        cipher.updateAAD(id.getBytes(StandardCharsets.UTF_8));
        byte[] iv = cipher.getIV();
        if (iv.length != IV_BYTES) throw new IOException("Unexpected IV size");
        byte[] encrypted = cipher.doFinal(key.getBytes(StandardCharsets.UTF_8));
        byte[] payload = ByteBuffer.allocate(iv.length + encrypted.length).put(iv).put(encrypted).array();
        if (!vault().edit().putString(id, Base64.encodeToString(payload, Base64.NO_WRAP)).commit()) {
            throw new IOException("Write failed");
        }
    }

    private String readKey(String id) throws Exception {
        String encoded = vault().getString(id, null);
        if (encoded == null) return null;
        byte[] payload = Base64.decode(encoded, Base64.NO_WRAP);
        if (payload.length < IV_BYTES + 16) throw new IOException("Invalid vault data");
        SecretKey key = vaultKey(false);
        if (key == null) throw new IOException("Vault unavailable");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, payload, 0, IV_BYTES));
        cipher.updateAAD(id.getBytes(StandardCharsets.UTF_8));
        return new String(cipher.doFinal(payload, IV_BYTES, payload.length - IV_BYTES), StandardCharsets.UTF_8);
    }

    private interface DeviceOperation {
        Object run() throws Exception;
    }

    private void background(MethodChannel.Result result, DeviceOperation operation, String failure) {
        io.execute(() -> {
            try {
                Object value = operation.run();
                runOnUiThread(() -> result.success(value));
            } catch (Exception e) {
                runOnUiThread(() -> result.error("device", failure, null));
            }
        });
    }

    @Override public void cleanUpFlutterEngine(FlutterEngine engine) {
        if (channel != null) channel.setMethodCallHandler(null);
        super.cleanUpFlutterEngine(engine);
    }

    @Override protected void onDestroy() {
        io.shutdown();
        super.onDestroy();
    }
}
