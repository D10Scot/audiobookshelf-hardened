// Socket.IO connections against the running server (known-defects KD-015: engine.io and ws are pinned outside what socket.io
// and socket.io-adapter declare). Speaks Engine.IO v4 / Socket.IO v5 with Node's built-in fetch and WebSocket, so nothing is added to the image.
// Each case completes the handshake and one 'ping' -> 'pong' event round trip (server/SocketAuthority.js).
// Run inside the container: docker exec -i <container> node --input-type=module - < tests/socketio.mjs
import assert from 'node:assert/strict'

const host = `127.0.0.1:${process.env.PORT}`
const PING = '42["ping"]'
const PONG = '42["pong"]'
const timeout = () => AbortSignal.timeout(10000)

async function openPolling(path) {
  const url = `http://${host}${path}/?EIO=4&transport=polling`
  const get = async (u, signal = timeout()) => {
    const r = await fetch(u, { signal })
    assert.equal(r.status, 200, `GET ${u}`)
    return (await r.text()).split('\x1e')
  }
  const [open] = await get(url)
  assert.equal(open[0], '0', `engine.io open packet: ${open}`)
  const { sid, upgrades } = JSON.parse(open.slice(1))
  const session = `${url}&sid=${sid}`
  const send = async (body) => {
    const r = await fetch(session, { method: 'POST', body, signal: timeout() })
    assert.equal(await r.text(), 'ok', `POST ${body}`)
  }
  const expect = async (prefix) => {
    const signal = timeout()
    const seen = []
    while (!seen.some((p) => p.startsWith(prefix))) {
      try {
        seen.push(...(await get(session, signal)))
      } catch (cause) {
        throw new Error(`${path} long-polling: no ${prefix} packet from the server, got [${seen}]`, { cause })
      }
    }
  }
  await send('40')
  await expect('40{')
  await send(PING)
  await expect(PONG)
  return { sid, upgrades, send }
}

function openWebSocket(path, query = '') {
  const ws = new WebSocket(`ws://${host}${path}/?EIO=4&transport=websocket${query}`)
  const queue = []
  let wake = () => {}
  let closed = false
  ws.onmessage = (e) => { queue.push(e.data); wake() }
  ws.onclose = ws.onerror = () => { closed = true; wake() }
  const expect = async (prefix) => {
    const signal = timeout()
    signal.onabort = () => wake()
    for (;;) {
      while (queue.length) if (queue.shift().startsWith(prefix)) return
      assert.ok(!closed && !signal.aborted, `${path} websocket: ${closed ? 'closed' : 'timed out'} waiting for the ${prefix} packet`)
      await new Promise((r) => { wake = r })
    }
  }
  const opened = new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve)
    ws.addEventListener('error', () => reject(new Error(`websocket to ${path} failed to open`)))
  })
  return { ws, opened, expect }
}

// '/socket.io' is upstream's legacy path; the web client uses the router base path (default /audiobookshelf).
for (const path of ['/socket.io', '/audiobookshelf/socket.io']) {
  const polling = await openPolling(path)
  await polling.send('1')
  console.log(`${path} long-polling: handshake and ping/pong ok`)

  const direct = openWebSocket(path)
  await direct.opened
  await direct.expect('0{')
  direct.ws.send('40')
  await direct.expect('40{')
  direct.ws.send(PING)
  await direct.expect(PONG)
  direct.ws.close()
  console.log(`${path} websocket: handshake and ping/pong ok`)

  // What the web client does: connect over long-polling, then upgrade the same session to a WebSocket.
  const session = await openPolling(path)
  assert.ok(session.upgrades.includes('websocket'), `no websocket upgrade offered: ${session.upgrades}`)
  const up = openWebSocket(path, `&sid=${session.sid}`)
  await up.opened
  up.ws.send('2probe')
  await up.expect('3probe')
  up.ws.send('5')
  up.ws.send(PING)
  await up.expect(PONG)
  up.ws.close()
  console.log(`${path} polling to websocket upgrade: ping/pong ok`)
}
process.exit(0)
