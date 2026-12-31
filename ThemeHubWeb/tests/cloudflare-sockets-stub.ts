export interface MockSocket {
  readable: ReadableStream<Uint8Array>;
  writable: WritableStream<Uint8Array>;
  close(): Promise<void>;
}

export type MockConnectFn = (address: { hostname: string; port: number }, options?: unknown) => MockSocket;

let mockConnectImpl: MockConnectFn | null = null;

export function setMockSocketConnect(fn: MockConnectFn | null): void {
  mockConnectImpl = fn;
}

export function connect(address: { hostname: string; port: number }, options?: unknown): MockSocket {
  if (mockConnectImpl) {
    return mockConnectImpl(address, options);
  }
  throw new Error("cloudflare:sockets is not available in unit tests");
}
