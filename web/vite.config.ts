import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// base relativa: el build funciona servido desde cualquier carpeta o hosting estático
export default defineConfig({
  plugins: [react()],
  base: './',
})
