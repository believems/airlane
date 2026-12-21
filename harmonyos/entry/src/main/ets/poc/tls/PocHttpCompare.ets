import { http } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { PocIdentity } from '../identity/PocIdentity';
import { PocDeviceInfo, pocDeviceInfoToJson } from '../discovery/PocDeviceInfo';
import { PocLog } from '../PocLog';

export interface PocHttpCompareResult {
  ok: boolean;
  statusCode: number;
  responseText: string;
  errorText: string;
}

/**
 * clientCert 需文件路径：PEM 落 cacheDir 两文件。
 */
function writeTextFile(path: string, content: string): void {
  const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, content);
  } finally {
    fs.closeSync(file);
  }
}

/**
 * http 模块对照通道（TLSSocket 手写通道的第二路对比）：同一 register 端点、
 * 同一自签 clientCert，走 @ohos.net.http。对自签对端未配置 caPath 时
 * TLS 校验不通过属预期对照结论，如实记录。
 */
export async function pocRegisterViaHttpModule(context: common.UIAbilityContext, host: string, port: number,
  identity: PocIdentity, own: PocDeviceInfo): Promise<PocHttpCompareResult> {
  const result: PocHttpCompareResult = {
    ok: false,
    statusCode: -1,
    responseText: '',
    errorText: ''
  };
  const certPath: string = `${context.cacheDir}/poc-client-cert.pem`;
  const keyPath: string = `${context.cacheDir}/poc-client-key.pem`;
  const client: http.HttpRequest = http.createHttp();
  try {
    writeTextFile(certPath, identity.certPem);
    writeTextFile(keyPath, identity.keyPem);
    const header: Record<string, string> = {
      'Content-Type': 'application/json',
      'Connection': 'close'
    };
    const clientCert: http.ClientCert = { certPath: certPath, keyPath: keyPath };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      extraData: pocDeviceInfoToJson(own),
      header: header,
      connectTimeout: 1000,
      readTimeout: 3000,
      usingCache: false,
      expectDataType: http.HttpDataType.STRING,
      clientCert: clientCert
    };
    const url: string = `https://${host}:${port}/api/localsend/v2/register`;
    PocLog.append('http-cmp', `POST ${url}（clientCert=${certPath}）`);
    const response: http.HttpResponse = await client.request(url, options);
    result.statusCode = response.responseCode;
    const raw: string | Object | ArrayBuffer = response.result;
    if (typeof raw === 'string') {
      result.responseText = raw;
    }
    result.ok = response.responseCode >= 200 && response.responseCode < 300;
    PocLog.append('http-cmp', `对照结果 ${response.responseCode}: ${result.responseText.slice(0, 200)}`);
  } catch (err) {
    result.errorText = (err as Error).message;
    PocLog.append('http-cmp', `预期失败（自签对端无 caPath，TLS 校验不通过）: ${result.errorText}`);
  } finally {
    client.destroy();
  }
  return result;
}
