import express from 'express';
import cors from 'cors';
import dotenv from 'dotenv';
// Cargar variables de entorno desde archivo .env (lo crearemos después)
dotenv.config();
// Crear la aplicación Express
const app = express();
// Puerto donde escuchará el servidor (si no está en .env, usa 3001)
const PORT = process.env.PORT || 3001;
// Middlewares (funciones que procesan las peticiones)
app.use(cors());           // Permite peticiones desde el frontend
app.use(express.json());   // Convierte el cuerpo de las peticiones a JSON
app.use(express.urlencoded({ extended: true })); // Procesa formularios
// Ruta de prueba para verificar que el servidor funciona
app.get('/api/health', (req, res) => {
    res.json({
        status: 'ok',
        message: 'Servidor funcionando correctamente',
        timestamp: new Date().toISOString()
      });
});
// Ruta raíz (opcional, solo informativa)
app.get('/', (req, res) => {
    res.send('API del Asistente IA - Bienvenido');
  });
// Iniciar el servidor
app.listen(PORT, () => {
    console.log("🚀 Servidor corriendo en http://localhost:${PORT}");
    console.log("📋 Ruta de prueba: http://localhost:${PORT}/api/health");
  });