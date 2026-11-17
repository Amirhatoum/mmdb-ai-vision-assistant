# MMDB Vision dashboard

The dashboard is an authenticated React/Vite client for the real Go API. It
does not contain sample metrics, placeholder memories or simulated video.

For local development:

```powershell
npm ci
npm run dev
```

Vite proxies `/api` to `http://127.0.0.1:8080`. Sign in with a signed MMDB JWT
for the same user as the mobile application. The token is kept only in
`sessionStorage` and is cleared when the tab is closed or the user signs out.

The container serves the compiled application and proxies `/api` to the
`backend` Compose service. Consented live frames are fetched transiently. They
are not written to browser storage or included in exports.
