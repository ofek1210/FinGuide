const fs = require('fs');
const os = require('os');
const path = require('path');
const request = require('supertest');
const createApp = require('../../app');

describe('Production frontend serving (FRONTEND_DIST_DIR)', () => {
  let distDir;
  const originalDist = process.env.FRONTEND_DIST_DIR;

  beforeAll(() => {
    distDir = fs.mkdtempSync(path.join(os.tmpdir(), 'finguide-dist-'));
    fs.writeFileSync(
      path.join(distDir, 'index.html'),
      '<!doctype html><div id="root"></div>'
    );
    fs.mkdirSync(path.join(distDir, 'assets'));
    fs.writeFileSync(path.join(distDir, 'assets', 'index-abc123.js'), '1;');
  });

  afterEach(() => {
    if (originalDist === undefined) delete process.env.FRONTEND_DIST_DIR;
    else process.env.FRONTEND_DIST_DIR = originalDist;
  });

  afterAll(() => {
    fs.rmSync(distDir, { recursive: true, force: true });
  });

  it('serves index.html for client-side routes', async () => {
    process.env.FRONTEND_DIST_DIR = distDir;
    const app = createApp();

    const routes = ['/', '/dashboard', '/payslips/history?highlight=2026-01'];
    const responses = await Promise.all(
      routes.map(route => request(app).get(route))
    );
    responses.forEach(res => {
      expect(res.status).toBe(200);
      expect(res.headers['content-type']).toMatch(/text\/html/);
      expect(res.text).toContain('id="root"');
    });
  });

  it('serves hashed assets with long-lived cache headers', async () => {
    process.env.FRONTEND_DIST_DIR = distDir;
    const app = createApp();

    const res = await request(app).get('/assets/index-abc123.js');
    expect(res.status).toBe(200);
    expect(res.headers['cache-control']).toContain('immutable');
  });

  it('keeps unknown API routes as JSON 404s', async () => {
    process.env.FRONTEND_DIST_DIR = distDir;
    const app = createApp();

    const res = await request(app).get('/api/does-not-exist');
    expect(res.status).toBe(404);
    expect(res.body).toEqual({ success: false, message: 'Route not found' });

    const bare = await request(app).get('/api');
    expect(bare.status).toBe(404);
    expect(bare.headers['content-type']).toMatch(/json/);
  });

  it('does not serve the SPA when FRONTEND_DIST_DIR is unset', async () => {
    delete process.env.FRONTEND_DIST_DIR;
    const app = createApp();

    const res = await request(app).get('/dashboard');
    expect(res.status).toBe(404);
  });
});
