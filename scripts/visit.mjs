// Visits one Kong from addresses of its choosing, named in X-Forwarded-For as a proxy in front would.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Agent, request } from 'node:http';

const host = process.argv[2];

function visit(site, ip, headers = {}, body, agent = undefined) {
    return new Promise((resolve, reject) => {
        const started = performance.now();
        const options = {
            agent: agent, hostname: host, port: 8000, path: '/page', method: body === undefined ? 'GET' : 'POST',
            headers: { host: site, 'x-forwarded-for': ip, ...headers },
        };
        request(options, (res) => {
            let text = '';
            res.setEncoding('utf8').on('data', (chunk) => (text += chunk)).on('end', () => resolve({
                status: res.statusCode, body: text, type: res.headers['content-type'], cache: res.headers['cache-control'],
                echoed: res.headers['x-body'], hop: res.headers['x-saw-hop'], ms: performance.now() - started,
            }));
        }).on('error', reject).end(body);
    });
}

for (let i = 0; ; i++) {
    const first = await visit('tag.test', '10.0.0.1').catch(() => undefined);
    if (first?.status === 200) {
        break;
    }
    assert.ok(i < 100 && !(first?.status < 500), `Kong isn't up: ${first?.status} ${first?.body}`);
    await new Promise((resolve) => setTimeout(resolve, 300));
}
const service = async (site, ip, headers) => {
    const res = await visit(site, ip, headers);
    assert.equal(res.status, 200, `${site} from ${ip}: ${res.status} ${res.body.slice(0, 200)}`);
    return JSON.parse(res.body);
};
const times = async (ip, key = 'test-key') => (await (await fetch('http://stand-in:9001/asked')).json())[`api-${host} ${key} ${ip}`] ?? 0;

const vpn = {
    country: 'NL', city: 'Amsterdam', asn: '39351', 'as-name': '31173 Services AB', 'network-type': 'hosting',
    company: '31173 Services Netherlands', 'company-domain': '31173.se', 'company-type': 'business',
    vpn: '1', 'vpn-provider': 'mullvad', proxy: '0', tor: '0', relay: '0', hosting: '1',
};
const forged = { 'x-internetdata-country': 'US', 'X-InternetData-Matched': 'x', 'X_InternetData_VPN': '0', 'X.InternetData.Tor': '0', 'X~InternetData-Relay': '1' };
// Kong drops what Connection names after plugins have run, so a visitor could hide what we say of them.
const hiding = { ...forged, connection: 'close, X-InternetData-VPN, x_internetdata_hosting ,X-Hop', 'x-hop': 'hop' };
for (const headers of [forged, hiding, { connection: 'X-InternetData-VPN' }]) {
    const res = await visit('tag.test', '185.65.134.1', headers);
    assert.deepEqual(JSON.parse(res.body), vpn, JSON.stringify(headers));
    assert.equal(res.hop, '', 'a hop-by-hop header of the visitor\'s own still goes no further');
}
assert.deepEqual(await service('tag.test', '10.9.8.7', hiding), {});
assert.equal((await service('tag.test', '2606:4700::1111', { traceparent: '00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01', cookie: 'session=1' }))['as-name'], 'Cloudflare, Inc.');
assert.equal((await visit('tag.test', '81.2.69.142', {}, 'a body')).echoed, 'a body');
assert.equal(await times('185.65.134.1'), 1);

const refused = await visit('refuse.test', '185.65.134.1');
assert.deepEqual([refused.status, refused.body, refused.type, refused.cache], [403, '{"error":"access denied"}', 'application/json', 'no-store']);
const page = await visit('refuse.test', '185.65.134.1', { accept: 'text/html' });
assert.deepEqual([page.status, page.type, page.cache], [403, 'text/html; charset=utf-8', 'no-store']);
assert.ok(page.body.includes('This site doesn&#39;t accept connections through a VPN or from a hosting or cloud network. Turn it off and reload the page.'), page.body);
assert.ok(page.body.includes('<code>185.65.134.1</code>'));
// A refused request's body isn't taken for the next request on its connection.
const line = new Agent({ keepAlive: true, maxSockets: 1 });
const [post, next] = await Promise.all([
    visit('refuse.test', '185.65.134.1', {}, `GET /smuggled HTTP/1.1\r\nHost: x\r\n\r\n${'x'.repeat(20000)}`, line),
    visit('refuse.test', '81.2.69.142', {}, undefined, line),
]);
line.destroy();
assert.deepEqual([post.status, next.status, JSON.parse(next.body).country], [403, 200, 'GB']);
const relay = await service('refuse.test', '146.75.128.1');
assert.deepEqual([relay.relay, relay.proxy, relay.matched], ['1', '1', undefined], 'a relay is no proxy and no hosting network');
assert.equal((await visit('refuse.test', '185.65.134.200')).status, 200, 'a range never looked up');
assert.equal(await times('185.65.134.200'), 0);

const logged = await service('log.test', '185.65.134.1');
assert.deepEqual([logged.matched, logged.vpn], ['vpn,country,asn,company', '1']);
assert.deepEqual(await service('quiet.test', '185.65.134.1', forged), { matched: 'vpn' });

// A consumer's own rules stand in for the route's, and a request with no credentials costs no lookup.
const before = await times('81.2.69.142', 'other-key');
assert.equal((await visit('consumer.test', '81.2.69.142')).status, 401);
assert.equal(await times('81.2.69.142', 'other-key'), before);
assert.equal((await visit('consumer.test', '185.65.134.1', { apikey: 'visitor' })).status, 403);
assert.equal((await visit('consumer.test', '185.65.134.1', { apikey: 'partner' })).status, 200);
// Two keys share no answers, since a plan decides what an answer holds.
assert.equal(await times('185.65.134.1', 'other-key'), 1);
assert.equal((await service('vault.test', '185.65.134.1')).country, 'NL', 'a key from the environment');
assert.equal(await times('185.65.134.1', 'vault-key'), 1);
assert.deepEqual(await service('no-vault.test', '185.65.134.1', forged), { error: 'settings' }, 'a key that is nowhere to be found');
assert.equal((await visit('no-vault-closed.test', '185.65.134.1', { accept: 'text/html' })).status, 403);
for (const ip of ['185.65.134.200', '81.2.69.142', '10.9.8.7', '198.18.0.5', '64:ff9b::a00:1']) {
    assert.deepEqual(await service('no-vault-closed.test', ip), { error: 'settings' }, `${ip} is never looked up, so never refused`);
}
assert.deepEqual(await service('no-vault-trial.test', '185.65.134.1'), { error: 'settings' }, 'log refuses no one');

// Requests from one address that come together share one lookup.
const together = await Promise.all(Array.from({ length: 30 }, () => visit('tag.test', '45.33.0.1')));
assert.deepEqual([new Set(together.map((got) => got.body)).size, await times('45.33.0.1')], [1, 1]);

const late = await visit('tag.test', '45.33.0.2');
assert.deepEqual(JSON.parse(late.body), { error: 'network' });
assert.ok(late.ms > 900 && late.ms < 2500, `a slow lookup held the visitor ${late.ms.toFixed(0)} ms`);
assert.equal((await visit('closed.test', '45.32.255.1', { accept: 'text/html' })).status, 403);
assert.deepEqual(await service('trial.test', '45.32.255.1'), { matched: 'unavailable', error: 'server_error' }, 'log refuses no one');

const each = async (site) => {
    const begun = performance.now();
    for (let i = 0; i < 200; i++) {
        await visit(site, '81.2.69.142');
    }
    return ((performance.now() - begun) / 200).toFixed(2);
};
await each('plain.test');
const took = (`a request takes ${await each('plain.test')} ms without it, ${await each('tag.test')} for a known visitor`);

// Kong refuses a configuration with a wrong setting, names it, and goes on with the one it had.
const config = readFileSync('/kong.yml', 'utf8');
for (const [setting, message] of [
    ['block_countries: [UK]', "which is not a two-letter country code: Britain's is GB"],
    ['block_countries: [KP], allow_countries: [US]', 'and allow_countries are both set'],
    ['block_countries: [KP], dict: nowhere', 'which this Kong has none of: set nginx_http_lua_shared_dict = nowhere 64m'],
    ['block_countries: [KP], blocks: [vpn]', 'unknown field'],
]) {
    const wrong = config.replace('block_countries: [KP, se]', setting);
    assert.notEqual(wrong, config);
    const answer = await fetch(`http://${host}:8001/config`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ config: wrong }),
    });
    const text = await answer.text();
    assert.ok(answer.status === 400 && text.includes(message), `${setting}: ${answer.status} ${text}`);
}
assert.equal((await visit('refuse.test', '185.65.134.1')).status, 403);

// Kong empties its own cache with each configuration it takes, and leaves a dictionary of ours alone.
const [ours, kongs] = ['45.33.0.5', '45.33.0.6'];
await visit('quiet.test', ours);
await visit('tag.test', kongs);
const again = await fetch(`http://${host}:8001/config`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ config: `${config}# again\n` }),
});
const taken = await again.text();
// An Enterprise gateway without a license takes no configuration by its Admin API.
if (again.status !== 403 || !taken.includes('license')) {
    assert.equal(again.status, 201, taken);
    for (let i = 0; await times(kongs) < 2; i++) {
        assert.ok(i < 40, 'the new configuration never came into use');
        await visit('tag.test', kongs);
        await new Promise((resolve) => setTimeout(resolve, 100));
    }
    await visit('quiet.test', ours);
    assert.equal(await times(ours), 1);
}
console.log(took);
