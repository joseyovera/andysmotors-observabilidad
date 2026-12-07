# Consultas PromQL para aislar fallas

Cada consulta responde una pregunta concreta frente al incidente. Todas se usan en los dashboards de Grafana y se pueden ejecutar en Prometheus, en **Graph**.

## 1. ¿Qué plataforma se puso lenta? Latencia p95 por plataforma

```promql
histogram_quantile(0.95,
  sum by (le, servicio) (rate(http_request_duration_seconds_bucket{job="andysmotors"}[1m]))
)
```

`rate` calcula cuántas peticiones cayeron en cada tramo de duración por segundo, `sum by (le, servicio)` las agrupa por plataforma conservando los tramos, y `histogram_quantile(0.95, …)` devuelve el tiempo bajo el cual responde el 95 % de las peticiones. Se compara contra el SLO de 2 s. **Aísla `db_lenta`**: suben stock, agenda, CRM y pagos a la vez, mientras la CPU sigue normal.

## 2. ¿La culpa es nuestra o del proveedor? Latencia p95 de la dependencia externa

```promql
histogram_quantile(0.95,
  sum by (le) (rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[1m]))
)
```

Mide lo que tarda el proveedor externo de pagos visto desde nuestra plataforma de Pagos. Si esta curva sube y la latencia propia de las demás plataformas no, el cuello de botella está afuera. **Aísla `gateway_lento`**, que en el post-mortem se trató como un ticket menor (P3) durante una hora.

## 3. ¿Qué plataforma está fallando? Porcentaje de errores 5xx

```promql
100 * sum by (servicio) (rate(http_requests_total{job="andysmotors", status_code=~"5.."}[1m]))
    / sum by (servicio) (rate(http_requests_total{job="andysmotors"}[1m]))
```

Divide las respuestas con error de servidor por el total de cada plataforma. El SLO de disponibilidad (99,5 %) permite como máximo 0,5 % de errores. **Aísla los errores del proveedor** que llegan a Pagos como 502.

## 4. ¿Está sana la máquina? CPU de la EC2

```promql
100 - (avg(rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)
```

Porcentaje de CPU ocupada según node_exporter. Es la consulta que **descarta** a la infraestructura como causa: durante todo el incidente la CPU se mantiene baja, igual que en el post-mortem (máximo 46 %). Demuestra por qué mirar solo la CPU produjo "ceguera técnica".

## 5. ¿Se está guardando lo que el cliente pide? (negocio)

```promql
100 * sum(increase(agendamientos_confirmados_total[5m]))
    / sum(increase(agendamientos_solicitados_total[5m]))
```

Porcentaje de agendamientos realmente guardados. Ninguna métrica técnica detecta `agenda_silenciosa` (responde 201, rápido y sin errores); esta sí: cae a 0 % en cuanto empieza la falla.
