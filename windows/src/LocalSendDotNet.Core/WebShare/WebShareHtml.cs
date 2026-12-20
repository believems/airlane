using System.IO;
using System.Net;
using System.Text;
using System.Text.Json;

namespace LocalSendDotNet;

internal static class WebShareHtml
{
    /// <summary>
    /// 访客页渲染：<paramref name="pinKnown"/>＝/t/{token} 命中后直带的口令
    /// （JS 装回 API 请求，免表单）；null＋口令开＝表单输码形态（替
    /// prompt() 原生弹窗）。API 端点 ?pin= query 输入形态保守不动。
    /// </summary>
    public static string Render(string title, bool pinRequired, WebShareMode mode, string? uiCulture, string? pinKnown = null)
    {
        var ui = CoreText.WebShare(uiCulture);
        return mode == WebShareMode.Receive
            ? RenderReceive(title, pinRequired, pinKnown, ui)
            : RenderDownload(title, pinRequired, pinKnown, ui);
    }

    /// <summary>
    /// 口令的页内 JSON 字面量（null＝null、字符串＝引号＋转义）：与
    /// <see cref="WebShareStrings.ToJson"/> 同用 Utf8JsonWriter（NativeAOT/
    /// trim 安全——反射序列化在 ilc 过 IL2026/IL3050），转义口径与既有行为
    /// 逐位一致（默认 JavaScriptEncoder，含 HTML 敏感字符 \u 转义）。
    /// </summary>
    private static string PinKnownScript(string? pinKnown)
    {
        if (pinKnown is null)
            return "null";
        using var stream = new MemoryStream();
        using var writer = new Utf8JsonWriter(stream);
        writer.WriteStringValue(pinKnown);
        writer.Flush();
        return Encoding.UTF8.GetString(stream.ToArray());
    }

    private static string RenderDownload(string title, bool pinRequired, string? pinKnown, WebShareStrings ui) => $$"""
        <!DOCTYPE html>
        <html lang="{{WebUtility.HtmlEncode(ui.HtmlLang)}}">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>{{WebUtility.HtmlEncode(title)}}</title>
        <style>
        :root { color-scheme: light dark; }
        body { font-family: system-ui, sans-serif; margin: 0 auto; padding: 24px; max-width: 40rem; }
        h1 { font-size: 1.5rem; margin: 0 0 16px; }
        a.file { display: flex; justify-content: space-between; gap: 16px; padding: 14px 0; border-bottom: 1px solid color-mix(in srgb, currentColor 16%, transparent); text-decoration: none; color: inherit; }
        .muted { opacity: .65; }
        .status { margin: 12px 0 20px; }
        form { display: flex; gap: 8px; margin: 0 0 16px; }
        form[hidden] { display: none; }
        input[type=text] { flex: 1; min-width: 0; padding: 10px 12px; border: 1px solid color-mix(in srgb, currentColor 28%, transparent); border-radius: 10px; background: transparent; color: inherit; font: inherit; }
        button[type=submit] { padding: 10px 16px; border: 1px solid color-mix(in srgb, currentColor 28%, transparent); border-radius: 10px; background: color-mix(in srgb, currentColor 8%, transparent); color: inherit; font: inherit; cursor: pointer; }
        </style>
        </head>
        <body>
        <h1>{{WebUtility.HtmlEncode(title)}}</h1>
        <p id="status" class="status muted"></p>
        <form id="pinForm" hidden>
          <input id="pinInput" type="text" autocomplete="off" aria-label="{{WebUtility.HtmlEncode(ui.PinPrompt)}}">
          <button type="submit">{{WebUtility.HtmlEncode(ui.PinPrompt)}}</button>
        </form>
        <div id="files"></div>
        <script>
        const pinRequired = {{(pinRequired ? "true" : "false")}};
        const pinKnown = {{PinKnownScript(pinKnown)}};
        const s = {{ui.ToJson()}};
        const numbers = new Intl.NumberFormat(s.htmlLang, { maximumFractionDigits: 1 });
        const status = document.getElementById('status');
        const box = document.getElementById('files');
        const form = document.getElementById('pinForm');
        const input = document.getElementById('pinInput');
        let pin = pinKnown;
        form.addEventListener('submit', event => {
          event.preventDefault();
          pin = input.value;
          form.hidden = true;
          start();
        });
        function formatSize(bytes) {
          if (bytes < 1024) return numbers.format(bytes) + ' B';
          if (bytes < 1048576) return numbers.format(bytes / 1024) + ' KB';
          return numbers.format(bytes / 1048576) + ' MB';
        }
        async function start() {
          if (pinRequired && !pin) {
            form.hidden = false;
            status.textContent = s.pinPrompt;
            return;
          }
          status.textContent = s.waiting;
          const response = await fetch('/api/localsend/v2/prepare-download?pin=' + encodeURIComponent(pin || ''), { method: 'POST' });
          if (response.status === 401) {
            status.textContent = s.incorrectPin;
            form.hidden = false;
            return;
          }
          if (response.status === 409) { status.textContent = s.busy; return; }
          if (response.status === 429) { status.textContent = s.rateLimited; return; }
          if (response.status === 403) { status.textContent = s.declined; return; }
          if (!response.ok) { status.textContent = s.requestFailed + response.status; return; }
          const data = await response.json();
          status.textContent = '';
          for (const file of data.files) {
            const link = document.createElement('a');
            link.className = 'file';
            link.href = '/api/localsend/v2/download?sessionId=' + encodeURIComponent(data.sessionId)
              + '&fileId=' + encodeURIComponent(file.id)
              + (pin ? '&pin=' + encodeURIComponent(pin) : '');
            const name = document.createElement('span');
            name.textContent = file.fileName;
            const size = document.createElement('span');
            size.className = 'muted';
            size.textContent = formatSize(file.size);
            link.append(name, size);
            box.append(link);
          }
        }
        start().catch(() => { document.getElementById('status').textContent = s.requestFailed.trim(); });
        </script>
        </body>
        </html>
        """;

    private static string RenderReceive(string title, bool pinRequired, string? pinKnown, WebShareStrings ui)
    {
        var strings = ui.ToJson();
        return $$"""
        <!DOCTYPE html>
        <html lang="{{WebUtility.HtmlEncode(ui.HtmlLang)}}">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>AirLane</title>
        <style>
        :root { color-scheme: light dark; }
        * { box-sizing: border-box; }
        body { font-family: system-ui, sans-serif; margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 24px; }
        main { width: min(100%, 34rem); text-align: center; }
        h1 { font-size: 2rem; margin: 0 0 32px; }
        button { width: 100%; min-height: 9rem; border: 1px solid color-mix(in srgb, currentColor 22%, transparent); border-radius: 18px; background: color-mix(in srgb, currentColor 6%, transparent); color: inherit; font: inherit; font-size: 1.25rem; cursor: pointer; }
        button:hover { background: color-mix(in srgb, currentColor 11%, transparent); }
        button:disabled { cursor: wait; opacity: .6; }
        .icon { display: block; font-size: 2.5rem; margin-bottom: 10px; }
        .status { min-height: 1.5rem; margin-top: 20px; opacity: .7; }
        input[type=file] { display: none; }
        form { display: flex; gap: 8px; margin: 0 0 16px; }
        form[hidden] { display: none; }
        form input[type=text] { flex: 1; min-width: 0; padding: 10px 12px; border: 1px solid color-mix(in srgb, currentColor 28%, transparent); border-radius: 10px; background: transparent; color: inherit; font: inherit; text-align: left; }
        form button { width: auto; min-height: 0; padding: 10px 16px; border: 1px solid color-mix(in srgb, currentColor 28%, transparent); border-radius: 10px; background: color-mix(in srgb, currentColor 8%, transparent); font-size: 1rem; }
        </style>
        </head>
        <body>
        <main>
          <h1>AirLane</h1>
          <form id="pinForm" hidden>
            <input id="pinInput" type="text" autocomplete="off" aria-label="{{WebUtility.HtmlEncode(ui.PinPrompt)}}">
            <button type="submit">{{WebUtility.HtmlEncode(ui.PinPrompt)}}</button>
          </form>
          <button id="pick" type="button"><span class="icon">↑</span><span id="pickText"></span></button>
          <input id="files" type="file" multiple>
          <p id="status" class="status"></p>
        </main>
        <script>
        const pinRequired = {{(pinRequired ? "true" : "false")}};
        const pinKnown = {{PinKnownScript(pinKnown)}};
        const s = {{strings}};
        const pick = document.getElementById('pick');
        const input = document.getElementById('files');
        const status = document.getElementById('status');
        const form = document.getElementById('pinForm');
        const pinInput = document.getElementById('pinInput');
        let pin = pinKnown;
        document.getElementById('pickText').textContent = s.pick;
        pick.addEventListener('click', () => input.click());
        input.addEventListener('change', () => upload(Array.from(input.files || [])));
        form.addEventListener('submit', event => {
          event.preventDefault();
          pin = pinInput.value;
          form.hidden = true;
          if (pendingFiles) upload(pendingFiles);
        });

        function createFileId() {
          if (window.crypto && typeof window.crypto.randomUUID === 'function')
            return window.crypto.randomUUID().replace(/-/g, '');

          const bytes = new Uint8Array(16);
          if (window.crypto && typeof window.crypto.getRandomValues === 'function') {
            window.crypto.getRandomValues(bytes);
          } else {
            for (let index = 0; index < bytes.length; index++)
              bytes[index] = Math.floor(Math.random() * 256);
          }
          return Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
        }

        function withCount(template, count) {
          return template.replace('{count}', new Intl.NumberFormat(s.htmlLang).format(count));
        }

        let pendingFiles = null;
        async function upload(files) {
          if (!files.length) return;
          if (pinRequired && !pin) {
            // 先口令后上传：待上传文件留存，表单提交后自动续传。
            pendingFiles = files;
            form.hidden = false;
            status.textContent = s.pinPrompt;
            return;
          }
          pendingFiles = null;
          pick.disabled = true;
          status.textContent = s.waiting;
          try {
            const metadata = files.map(file => ({
              id: createFileId(),
              fileName: file.name,
              size: file.size,
              fileType: file.type || 'application/octet-stream'
            }));
            const preparedResponse = await fetch('/api/localsend/v2/prepare-web-upload?pin=' + encodeURIComponent(pin || ''), {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ files: metadata })
            });
            if (preparedResponse.status === 401) {
              pendingFiles = files;
              status.textContent = s.incorrectPin;
              form.hidden = false;
              return;
            }
            if (preparedResponse.status === 429) throw new Error(s.rateLimited);
            if (preparedResponse.status === 403) throw new Error(s.declined);
            if (preparedResponse.status === 408) throw new Error(s.timedOut);
            if (preparedResponse.status === 413) throw new Error(s.tooLarge);
            if (!preparedResponse.ok) throw new Error(s.requestFailed + preparedResponse.status);
            const prepared = await preparedResponse.json();
            let uploaded = 0;
            for (let index = 0; index < files.length; index++) {
              const token = prepared.files[metadata[index].id];
              if (!token) continue;
              status.textContent = s.uploading + ' ' + (index + 1) + '/' + files.length + ': ' + files[index].name;
              const response = await fetch('/api/localsend/v2/upload?sessionId=' + encodeURIComponent(prepared.sessionId)
                + '&fileId=' + encodeURIComponent(metadata[index].id)
                + '&token=' + encodeURIComponent(token), {
                  method: 'POST',
                  headers: { 'Content-Type': metadata[index].fileType },
                  body: files[index]
                });
              if (!response.ok) throw new Error(s.uploadFailed + ': ' + response.status);
              uploaded++;
            }
            status.textContent = uploaded
              ? withCount(new Intl.PluralRules(s.htmlLang).select(uploaded) === 'one' ? s.sentFile : s.sentFiles, uploaded)
              : s.noneAccepted;
          } catch (error) {
            status.textContent = error instanceof Error ? error.message : s.uploadFailed;
          } finally {
            pick.disabled = false;
            input.value = '';
          }
        }
        </script>
        </body>
        </html>
        """;
    }
}
