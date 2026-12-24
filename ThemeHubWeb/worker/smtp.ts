import { connect } from "cloudflare:sockets";

export interface SmtpSendOptions {
  host: string;
  port: number;
  user: string;
  pass: string;
  fromName: string;
  to: string;
  subject: string;
  html: string;
}

function encodeBase64Utf8(str: string): string {
  const bytes = new TextEncoder().encode(str);
  let bin = "";
  const step = 0x8000;
  for (let i = 0; i < bytes.length; i += step) {
    bin += String.fromCharCode(...bytes.subarray(i, i + step));
  }
  return btoa(bin);
}

function wrap76(b64: string): string {
  const lines: string[] = [];
  for (let i = 0; i < b64.length; i += 76) {
    lines.push(b64.slice(i, i + 76));
  }
  return lines.join("\r\n");
}

function sanitizeHeaderAddr(addr: string): string {
  return addr.replace(/[\r\n<>]/g, "").trim();
}

/**
 * Minimal implicit-TLS SMTPS client (port 465, e.g. smtp.qq.com:465) over Cloudflare Workers TCP sockets.
 */
export async function sendSmtpEmail(opts: SmtpSendOptions): Promise<void> {
  const user = sanitizeHeaderAddr(opts.user);
  const to = sanitizeHeaderAddr(opts.to);
  const domain = user.split("@")[1] || "huaiju.xyz";

  const socket = connect(
    { hostname: opts.host, port: opts.port },
    { secureTransport: "on", allowHalfOpen: false }
  );

  const reader = socket.readable.getReader();
  const writer = socket.writable.getWriter();
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();
  let buffer = "";

  async function readResponse(): Promise<{ code: number; text: string }> {
    const lines: string[] = [];
    while (true) {
      let idx = buffer.indexOf("\n");
      while (idx === -1) {
        const { value, done } = await reader.read();
        if (done) throw new Error(`SMTP 连接意外断开 (${lines.join(" | ")})`);
        buffer += decoder.decode(value, { stream: true });
        idx = buffer.indexOf("\n");
      }
      const line = buffer.slice(0, idx).replace(/\r$/, "");
      buffer = buffer.slice(idx + 1);
      if (!line) continue;
      lines.push(line);
      // RFC 5321: final line has space after 3-digit reply code (e.g. "250 OK", not "250-...")
      if (/^\d{3}(?: |$)/.test(line)) {
        return { code: Number(line.slice(0, 3)), text: lines.join("\n") };
      }
    }
  }

  async function cmd(line: string, expectedCodes: number[]): Promise<void> {
    await writer.write(encoder.encode(line + "\r\n"));
    const res = await readResponse();
    if (!expectedCodes.includes(res.code)) {
      throw new Error(`SMTP ${res.code}: ${res.text}`);
    }
  }

  try {
    const greeting = await readResponse();
    if (greeting.code !== 220) {
      throw new Error(`SMTP greeting ${greeting.code}: ${greeting.text}`);
    }

    await cmd(`EHLO ${domain}`, [250]);
    await cmd("AUTH LOGIN", [334]);
    await cmd(encodeBase64Utf8(user), [334]);
    await cmd(encodeBase64Utf8(opts.pass), [235]);
    await cmd(`MAIL FROM:<${user}>`, [250]);
    await cmd(`RCPT TO:<${to}>`, [250, 251]);
    await cmd("DATA", [354]);

    const rawMime = [
      `From: =?UTF-8?B?${encodeBase64Utf8(opts.fromName)}?= <${user}>`,
      `To: <${to}>`,
      `Subject: =?UTF-8?B?${encodeBase64Utf8(opts.subject)}?=`,
      `Date: ${new Date().toUTCString()}`,
      `Message-ID: <${crypto.randomUUID()}@${domain}>`,
      "MIME-Version: 1.0",
      "Content-Type: text/html; charset=UTF-8",
      "Content-Transfer-Encoding: base64",
      "",
      wrap76(encodeBase64Utf8(opts.html)),
      ".",
    ].join("\r\n");

    await writer.write(encoder.encode(rawMime + "\r\n"));
    const dataRes = await readResponse();
    if (dataRes.code !== 250) {
      throw new Error(`SMTP DATA ${dataRes.code}: ${dataRes.text}`);
    }

    await writer.write(encoder.encode("QUIT\r\n")).catch(() => {});
  } finally {
    try {
      reader.releaseLock();
    } catch {
      // ignore
    }
    try {
      writer.releaseLock();
    } catch {
      // ignore
    }
    await socket.close().catch(() => {});
  }
}
