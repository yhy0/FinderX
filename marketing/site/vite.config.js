import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

const root = import.meta.dirname

export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    assetsDir: 'assets',
    sourcemap: false,
    rollupOptions: {
      input: {
        main: resolve(root, 'index.html'),
        alternatives: resolve(root, 'alternatives/index.html'),
        'clipboard-manager': resolve(root, 'clipboard-manager/index.html'),
        'dual-pane-finder': resolve(root, 'dual-pane-finder/index.html'),
      },
    },
  },
})
