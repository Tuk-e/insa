# INSA · Sistema de gestión de obras (fase 0, demo)

Sistema web para INTERNACIONAL NAVES S.A. (estructuras metálicas de alma llena). La fase 0 cubre lo que hoy está en papel y lo que más desvío genera: obras con presupuesto en ARS y USD, parte diario con días perdidos, caja chica y rendiciones, remitos internos y guías de transporte, piezas identificadas con QR, y tableros de costo y avance por obra.

Especificación completa: documento "INSA – Especificación de requerimientos del sistema de gestión" (los códigos OB-, PE-, RE-, ST-, PL-, TB- de este repo remiten a ella).

> **Demo:** los datos de `supabase/seed.sql` son ficticios salvo los de la empresa y los nombres de obras y clientes. Valores hora, tipo de cambio, montos y personal son inventados.

## Qué incluye

| Pantalla | Qué resuelve | Requerimientos |
|---|---|---|
| Tablero | Obras activas con semáforo de costo (CPI) y plazo (SPI), margen proyectado en USD, alertas | TB-01, PL-03 |
| Obra | Presupuesto contra real por rubro (USD/ARS), avance por etapa, días perdidos por causa, órdenes con los estados de la planilla, costos imputados | OB-01 a OB-07, PL-01, PL-02, PL-06 a PL-09 |
| Parte diario | Personal presente, horas, kg montados, horas improductivas por causa y responsable; cierre por otra persona | PE-02 a PE-04, PE-13, PL-06, PL-07 |
| Caja chica | Saldo, saldo proyectado y monto a reponer por líder; aprobación con motivo de rechazo | RE-01 a RE-04, APP-02, APP-05 |
| Personal | Alta, edición y baja de empleados (UOCRA/UOM, categoría, valor hora, obra); caja chica para líderes | PE-01 |
| Vales de producción | Material consumido contra una orden (descuenta stock de planta), horas de taller, piezas terminadas con kg reales; rendimiento | FA-02, FA-03, FA-04, FA-08 |
| Stock › Existencias | Catálogo, stock por depósito valorizado a costo promedio, ingresos, transferencias, consumos, stock mínimo | ST-01 a ST-03, ST-07, ST-08 |
| Stock › Compras | Proveedores, órdenes de compra imputadas a obra o a stock, aprobación por otra persona, PDF para el proveedor, recepción contra remito del proveedor (con foto) que ingresa al depósito o carga el costo de la obra; alerta de entregas atrasadas | CO-02, CO-03, CO-05 a CO-08 |
| Vehículos y equipos | Alta con ubicación actual (obra o lugar) y agenda semanal de reservas sin superposición | ST-10, APP-09 |
| Stock › Remitos y entregas | Remito interno o entrega de mercadería a una persona, imprimible con encabezado de INSA; número de remito legal y COT con alerta si faltan | ST-04 |
| Stock › Guías | Costo de viaje con costo estándar por km del vehículo propio o factura del flete, imputado a la obra; $/t por obra | ST-05, TB-02 |
| Piezas y QR | Código OBRA-MARCA-NN, etiquetas QR, ficha de pieza con ciclo de vida y marcado de montaje | DOC-11, FA-07 (adelantado) |
| Reportes | Pre-liquidación de jornales por quincena separada UOCRA/UOM, comparativo de estado de obras, días perdidos | PE-05, PE-06, PE-11 a PE-14, PL-09 |
| Configuración | Cargas sociales, fondo de cese UOCRA, recargo de extras, costo de vehículos, tipo de cambio | OB-10, ST-05 |

Reglas que impone la base de datos (no solo la pantalla): quien carga un parte o un gasto no lo aprueba; un parte cerrado no se edita; rechazo con motivo; toda alta, cambio o baja queda en `insa.auditoria` con usuario, fecha y valores anterior y nuevo.

## Indicadores (cómo se calculan)

- **CPI** = presupuesto × avance real / costo real. Menor a 1: gasta más de lo que avanza.
- **SPI** = avance real / avance planificado (lineal entre las fechas de cada etapa, ponderado por peso).
- **Semáforo**: verde ≥ 0,95; amarillo 0,85 a 0,95; rojo < 0,85.
- **Costo proyectado** = costo real + presupuesto × (1 − avance). **Margen proyectado** = contrato − costo proyectado.
- Todo se compara en **USD al tipo de cambio de cada fecha**: con inflación, sumar pesos de distintos meses contra un contrato en dólares da márgenes falsos.
- **Horas improductivas**: se valúan al costo hora promedio del parte y se restan del rubro montaje (no se cuentan dos veces).
- **Costo de mano de obra** = horas × valor hora × (1 + cargas sociales) × (1 + fondo de cese si UOCRA); extras con recargo. Porcentajes editables en Configuración (confirmar con el estudio contable).
- **Costo de vehículo propio por km** = costo fijo mensual / km mensuales + consumo × precio del gasoil / 100. Viaje = km × costo/km + días de chofer × costo diario + peajes.

## Estructura

```
supabase/
  migrations/        esquema "insa", vistas de costo e indicadores, RLS
  seed.sql           datos de demo (se puede volver a correr)
  usuarios_demo.sql  alta de usuarios en INSA
  instalacion_completa.sql  migraciones + seed en un archivo, para el SQL Editor
  actualizacion_desde_v1.sql  para una base que ya tenía la primera versión (migraciones 1 a 3)
  actualizacion_compras.sql   para una base que ya tenía la versión con stock y equipos (migraciones 1 a 5)
  actualizacion_comprobantes.sql  para una base con migraciones 1 a 6: reglas de comprobantes, no recarga datos
  actualizacion_impresiones.sql  para una base con migraciones 1 a 7: control de copias ORIGINAL / DUPLICADO, no recarga datos
  tests/             prueba en Postgres local con verificaciones de reglas
web/                 React + Vite + supabase-js (SPA)
```

## Aislamiento en el proyecto Supabase compartido

El proyecto Supabase usado para la demo aloja otro sistema en el esquema `public`. Todo INSA vive en el esquema propio **`insa`**: las migraciones no crean, modifican ni borran nada fuera de él, ni agregan triggers a `auth.users`. Las políticas RLS exigen que el usuario esté dado de alta y activo en `insa.perfiles`, así que un usuario del otro sistema no ve datos de INSA.

Lo que sí se comparte: la lista de usuarios de Supabase Auth. Un usuario creado para INSA puede iniciar sesión en el otro sistema si ese sistema acepta a cualquier usuario autenticado. Revisarlo antes de crear usuarios, o mover INSA a un proyecto propio para producción.

## Instalación

1. **Base de datos.** En Supabase > SQL Editor, pegar y correr `supabase/instalacion_completa.sql` (o aplicar las migraciones con la CLI y luego `seed.sql`).
2. **Exponer el esquema.** Supabase > Project Settings > API (Data API) > "Exposed schemas": agregar `insa` sin quitar los que ya están ([guía](https://supabase.com/docs/guides/api/using-custom-schemas)).
3. **Usuarios.** Authentication > Users > Add user (email y contraseña, con "Auto Confirm"). Después correr `supabase/usuarios_demo.sql` con los emails reales.
4. **Web.** En `web/`, copiar `.env.example` a `.env.local` con la URL del proyecto y la clave publicable (Settings > API), y:
   ```
   npm install
   npm run dev      # desarrollo en http://localhost:5173
   npm run build    # genera web/dist para publicar en cualquier hosting estático
   ```
   `web/dist` se puede publicar en Cloudflare Pages, Netlify o Vercel (variables `VITE_SUPABASE_URL` y `VITE_SUPABASE_KEY`, comando `npm run build`, carpeta `web/dist`). La clave publicable es pública por diseño; la seguridad la dan las políticas RLS.

## Pruebas

```
PGHOST=localhost PGUSER=postgres PGPASSWORD=... sh supabase/tests/probar_local.sh
```
Crea una base `insa_test`, aplica migraciones y datos, y verifica: mano de obra sin doble conteo, saldos de caja chica, costo de viajes, alertas de remitos, bloqueo de partes cerrados, formato de códigos de pieza, validación de CUIT y que la pre-liquidación cuadre con los partes.

## Pendiente antes de producción

- Permisos por rol y por obra (hoy, dentro de INSA, todos ven y cargan todo).
- Fotos de partes y de montaje (las de comprobantes de gastos y costos ya se suben al bucket privado `insa`).
- Segundo factor para Dirección y Administración (US-04).
- Tipo de cambio diario automático y fórmula de ajuste de contratos en pesos.
- Valores reales de convenio UOCRA/UOM por categoría con vigencia (PE-11).
- Proyecto Supabase propio, con respaldo y entornos de prueba y producción separados (NF-11).
