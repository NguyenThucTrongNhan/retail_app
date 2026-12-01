// Local shared entry point for the mobile app; separate from the tax stack.
const http = require('node:http');
const proxy = http.createServer((request, response) => {
  const port = request.url.startsWith('/api/v1/auth/') ? 18082 : 18080;
  if (request.url.startsWith('/api/v1/search/')) {
    response.writeHead(503, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify({ error: 'Retail vision service is not configured on this dev proxy' }));
    return;
  }
  const upstream = http.request({ hostname: '127.0.0.1', port,
    path: request.url, method: request.method,
    headers: { ...request.headers, host: `127.0.0.1:${port}` } }, result => {
    response.writeHead(result.statusCode, result.headers);
    result.pipe(response);
  });
  upstream.setTimeout(35000, () => upstream.destroy());
  upstream.on('error', () => {
    if (!response.headersSent) response.writeHead(502, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify({ error: 'Retail upstream unavailable' }));
  });
  request.on('aborted', () => upstream.destroy());
  request.pipe(upstream);
});
proxy.listen(18088, '127.0.0.1', () => console.log('Retail local proxy: http://localhost:18088'));
