// The InternetData API, on 9001, and a service behind Kong that answers with the headers it got, on 9002.
import { createServer } from 'node:http';

const signals = ['vpn', 'tor', 'relay', 'resproxy', 'dcproxy', 'mobproxy', 'ispproxy', 'pubproxy', 'hosting', 'smtp'];
const none = Object.fromEntries(signals.map((signal) => [`is_${signal}`, false]));
const known = {
    '185.65.134.1': {
        is_vpn: true, is_hosting: true, vpn: { provider: 'mullvad' }, location: { country: 'NL', city: 'Amsterdam' },
        asn: { asn: 39351, name: '31173 Services AB', type: 'hosting' },
        company: { name: '31173 Services Netherlands', domain: '31173.se', type: 'business' },
    },
    '81.2.69.142': { location: { country: 'GB', city: 'London' }, asn: { asn: 20712, name: 'Andrews & Arnold', type: 'isp' } },
    '146.75.128.1': { is_relay: true, is_resproxy: true, is_hosting: true, location: { country: 'US' }, asn: { asn: 54113, name: 'Fastly, Inc.' } },
    '2606:4700::1111': { location: { country: 'US' }, asn: { asn: 13335, name: 'Cloudflare, Inc.', type: 'hosting' } },
    '45.33.0.1': { location: { country: 'US' }, asn: { asn: 63949, name: 'Slow, Inc.' }, delay: 300 },
    '45.33.0.5': { location: { country: 'US' } },
    '45.33.0.6': { location: { country: 'US' } },
    '45.33.0.2': { location: { country: 'US' }, delay: 6000 },
};
const asked = {};

createServer((req, res) => {
    const ip = decodeURIComponent(req.url.slice(1));
    if (ip === 'asked') {
        res.end(JSON.stringify(asked));
        return;
    }
    const key = req.headers.authorization?.replace('Bearer ', '');
    const caller = `${req.headers.host.split(':')[0]} ${key} ${ip}`;
    asked[caller] = (asked[caller] ?? 0) + 1;
    // Nothing of the visitor's but their address.
    const more = Object.keys(req.headers).filter((name) => !['host', 'authorization', 'accept', 'user-agent', 'connection', 'content-length'].includes(name));
    const allowed = ['test-key', 'other-key', 'vault-key'].includes(key) && more.length === 0
        && /^internetdata-kong\/\d+\.\d+\.\d+ internetdata-openresty\/\d+\.\d+\.\d+( |$)/.test(req.headers['user-agent']);
    const found = known[ip];
    setTimeout(() => {
        res.writeHead(!allowed ? 401 : (found ? 200 : 500), { 'content-type': 'application/json' });
        res.end(JSON.stringify(found ? { ip: ip, ...none, vpn: {}, bot: {}, company: { name: '', domain: '', type: '' }, ...found } : {}));
    }, found?.delay ?? 0);
}).listen(9001);

// What reached the service, in any spelling it might read as one of ours.
createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => (body += chunk)).on('end', () => {
        const ours = Object.entries(req.headers).filter(([name]) => /^x[^a-z0-9]internetdata/.test(name));
        res.writeHead(200, { 'content-type': 'application/json', 'x-body': body, 'x-saw-hop': req.headers['x-hop'] ?? '' });
        res.end(JSON.stringify(Object.fromEntries(ours.map(([name, value]) => [name.replace(/^x-internetdata-/, ''), value]))));
    });
}).listen(9002);
