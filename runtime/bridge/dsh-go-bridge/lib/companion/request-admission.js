// WebServer has already authenticated native requests. Retain its Peer for
// nested routes without reading another plugin's authentication service scope.
const peers = new WeakMap();

export function requestAdmission(ctx, request, peer) {
  if (peer !== undefined) peers.set(request, peer);
  else peer = peers.get(request);
  if (peer !== undefined) {
    return peer.signal.aborted || request.socket?.destroyed
      ? {rejection: 401} : {peer};
  }
  const connection = ctx?.get('connection');
  if (typeof connection?.admit === 'function') return connection.admit(request);
}
