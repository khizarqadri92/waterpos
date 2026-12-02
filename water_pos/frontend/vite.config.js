import { defineConfig, loadEnv } from "vite";
import react from "@vitejs/plugin-react";
import { resolve } from "node:path";

// Port for this app: set VITE_PORT in frontend\.env to change it (default 5180).
// In development, /api/* is forwarded to FastAPI, so the browser never hits CORS.
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), "");
  const target = env.VITE_API_TARGET || "http://localhost:8010";
  const port = Number(env.VITE_PORT) || 5180;
  return {
    plugins: [react()],
    server: {
      port,
      strictPort: true, // fail clearly instead of silently jumping to another port
      proxy: {
        "/api": { target, changeOrigin: true },
        "/health": { target, changeOrigin: true },
      },
    },
    preview: { port, strictPort: true },
    // two apps: the shop's screens (index.html) and the customers' app (my/index.html, opened at /my/)
    build: { rollupOptions: { input: { main: resolve(process.cwd(), "index.html"), customer: resolve(process.cwd(), "my/index.html"), getapp: resolve(process.cwd(), "app/index.html") } } },
  };
});
