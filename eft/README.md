# EFT · Plan de mejora de observabilidad para AndysMotors frente al incidente INC-2026-1114

**Evaluación Final Transversal · ADY1103 Monitoreo y Observabilidad**
**Autor:** Jose Yovera · Rol: Ingeniero de Observabilidad e Infraestructura

---

## Declaración de uso de Inteligencia Artificial

Para el desarrollo de esta evaluación se utilizó **Claude**, de la empresa Anthropic, en el rol de tutor técnico de infraestructura. Se usó para explicar conceptos, proponer el orden de trabajo, preparar borradores de los archivos de configuración (Terraform, `prometheus.yml`, dashboards de Grafana y configuración del CloudWatch Agent) y revisar las evidencias a medida que se obtenían. La ejecución en AWS Learner Lab, el despliegue, la simulación del incidente, la captura de evidencias y la validación de cada resultado fueron realizadas por mí, paso a paso.

Prompt utilizado:

> *"Estoy desarrollando la evaluación final transversal de la asignatura de monitoreo y observabilidad. Quiero que asumas el rol de tutor experto en la materia: no resuelvas el trabajo por mí, sino que guíame paso a paso como lo haría un docente, explicándome el porqué de cada decisión técnica y revisando mis resultados, porque mi objetivo es aprender a implementar y defender la solución."*

---

## Índice

1. [Introducción](#1-introducción)
2. [Planteamiento del problema](#2-planteamiento-del-problema)
3. [Objetivos de la observabilidad](#3-objetivos-de-la-observabilidad)
4. [Desarrollo de la solución](#4-desarrollo-de-la-solución)
5. [Conclusiones](#5-conclusiones)
6. [Cómo reproducir esta solución](#6-cómo-reproducir-esta-solución)

---

## 1. Introducción

AndysMotors es una empresa chilena dedicada a la venta presencial de vehículos nuevos y usados, con cinco sucursales: Santiago Centro, Providencia, Maipú, Concepción y Viña del Mar. Su modelo de negocio depende de una cadena digital que el cliente no ve completa. El sitio web no vende: permite consultar el catálogo y **agendar una visita**. La venta la cierra un ejecutivo en el **CRM**, y la reserva o el pie se cobra en la **plataforma de Pagos**, que autoriza cada transacción con un proveedor externo. Si cualquiera de esos eslabones falla, la venta se pierde, aunque el sitio web siga funcionando.

A lo largo del semestre se construyó la observabilidad de esta empresa por etapas: en la EP1 se definieron sus niveles de servicio, en la EP2 se implementó un stack de métricas con Prometheus y Grafana, en la EP3 se centralizaron los logs en Amazon CloudWatch y en la EP4 se auditó el costo de esa telemetría con un enfoque FinOps. Sin embargo, al momento del incidente que analiza este informe, nada de eso estaba implementado en producción. Este documento presenta el plan de mejora integral que une esas cuatro piezas en una sola solución, la implementa sobre el entorno del caso y demuestra, reproduciendo el incidente, que habría permitido detectarlo en minutos.

## 2. Planteamiento del problema

El sábado 14 de noviembre de 2026, durante la Feria de Usados Certificados, la campaña más importante del semestre, AndysMotors sufrió el incidente **INC-2026-1114**, clasificado como Nivel 1. Entre las 10:12 y las 14:50 se encadenaron cuatro fallas. Un despliegue de Agenda empezó a confirmar visitas sin guardarlas, respondiendo `201 Created` a cada cliente. Una consulta de Marketing sin índice degradó la base de datos central. El proveedor externo de pagos se volvió lento y luego rechazó cerca del 45 % de las autorizaciones. Y una medida de mitigación desactivó la vinculación de oportunidades con sus clientes en el CRM.

Lo más grave no fueron las fallas, sino su duración. **Ninguna alerta se disparó en 4 horas y 38 minutos**. Los paneles de CloudWatch se mantuvieron en verde: la CPU de las instancias nunca superó el 46 %, los *health checks* respondían `200` y el balanceador no registró caídas. El incidente lo detectó la sucursal Maipú a las 13:20, cuando nueve clientes llegaron con su confirmación en el teléfono y no figuraban en el sistema. El tiempo hasta detectar (MTTD) fue de **3 horas y 8 minutos**, y el tiempo hasta restablecer el servicio (MTTR) de 4 horas y 38 minutos.

El impacto fue de **486 agendamientos perdidos, 163 oportunidades sin cliente y 229 pagos fallidos de 412**, con un impacto económico directo de **CLP 154.843.440** (unos USD 163.000), sin contar las 38 reseñas de una estrella que recibió la empresa en las 48 horas siguientes.

Los niveles de servicio comprometidos se incumplieron así durante la ventana de 10:00 a 15:00. La **disponibilidad técnica**, cuyo SLO es de al menos 99,5 % y cuyo SLA comprometido es de 99,0 %, llegó a 98,6 % en el total de plataformas y a solo 85,9 % en Pagos, incumpliendo tanto el SLO como el SLA. La **latencia p95**, con SLO de 2 segundos y SLA de 3 segundos, llegó a 7,4 segundos en Pagos, incumpliendo ambos, mientras el sitio web quedó al límite con 1,9 segundos. El **éxito de negocio de Agenda**, con SLO de 99 % y SLA de 98 %, cayó a **0 %** entre las 10:12 y las 14:50. El presupuesto de error mensual de los tres SLO se consumió completo en un solo día.

La causa raíz identificada en el post-mortem es la **ausencia de observabilidad orientada al negocio**. Las señales existían: la métrica `agendamientos_confirmados_total` se quedó plana mientras `agendamientos_solicitados_total` seguía subiendo, y los logs registraban cada agendamiento descartado con su sucursal. Pero nadie recolectaba, graficaba ni alertaba esas señales. La observabilidad se había diseñado mirando la infraestructura (CPU, memoria, disponibilidad del proceso) y no los resultados del negocio. A esto se le llama **ceguera técnica**: la plataforma parecía sana mientras el negocio perdía dinero.

## 3. Objetivos de la observabilidad

El objetivo general es que, si el incidente se repite, **se detecte en minutos y se pueda medir cuánto dinero se está perdiendo mientras ocurre**. Para lograrlo se plantean cinco objetivos específicos, alineados con las acciones correctivas AC-1 a AC-7 del post-mortem.

El primero es **ver la infraestructura con precisión técnica**: medir la EC2 con node_exporter y las plataformas con métricas RED (tasa, errores y latencia p95), incluyendo la latencia del proveedor externo, para distinguir un problema propio de uno de terceros. El segundo es **ver el negocio**: comparar en tiempo real lo que los clientes piden con lo que el sistema realmente guarda, en agendamientos, oportunidades y pagos. El tercero es **traducir la falla a pesos**, valorizando cada evento perdido con los parámetros económicos de la Gerencia Comercial y mostrándolo junto al costo de la observabilidad. El cuarto es **centralizar los logs** de las seis plataformas y convertirlos en métricas y alarmas que avisen a soporte automáticamente por correo. El quinto es **atribuir el costo** de toda la solución mediante etiquetas y justificarlo financieramente frente a las pérdidas del incidente.

## 4. Desarrollo de la solución

### 4.1 Arquitectura propuesta

La solución combina un stack Open Source con servicios administrados de AWS, porque cada uno resuelve una parte distinta del problema.

```mermaid
flowchart LR
    subgraph EC2["EC2 t3.medium · AndysMotors-EFT"]
        APP["6 plataformas del caso<br/>web · stock · agenda · crm · pagos · gateway"]
        HAP["HAProxy"]
        NE["node_exporter"]
        PR["Prometheus<br/>scrape cada 15 s"]
        GF["Grafana<br/>3 dashboards"]
        AG["CloudWatch Agent"]
        APP -- "/metrics" --> PR
        HAP -- "/metrics" --> PR
        NE -- "CPU · memoria · disco" --> PR
        PR --> GF
        APP -- "/var/log/andysmotors/*.log" --> AG
    end
    AG --> LG["CloudWatch Logs<br/>/andysmotors/eft · 14 días"]
    LG --> MF["5 filtros métricos<br/>namespace AndysMotors"]
    MF --> AL["3 alarmas de negocio"]
    AL --> SNS["Amazon SNS"] --> MAIL["Correo a soporte"]
    LG & MF & AL --> DB["Dashboard unificado<br/>AndysMotors-EFT-Incidente"]
```

**Prometheus y Grafana** se encargan de las métricas que las aplicaciones ya exponían en `/metrics` y que nadie recolectaba. Prometheus las lee cada 15 segundos sin costo por métrica, lo que permite tener alta resolución y muchas series (latencias por plataforma, histogramas, métricas de negocio por sucursal) sin que la factura crezca. Grafana permite construir dashboards con lenguaje adaptado a cada audiencia y con semaforización basada en los SLO.

**Amazon CloudWatch** se encarga de lo que necesita vivir fuera de la instancia: los logs centralizados, su procesamiento con filtros métricos y las alarmas que avisan a soporte. Si la EC2 se cae, la alarma y el historial de logs siguen en AWS, y el aviso por SNS llega aunque nadie esté mirando un dashboard.

Toda la solución se despliega en **una sola instancia EC2 t3.medium** (4 GB de RAM), porque corren once contenedores: las seis plataformas, la base de datos, el balanceador, Prometheus, Grafana y node_exporter. Con una t3.small la instancia se queda sin memoria durante la simulación. Se eligió una sola instancia por simplicidad y costo en el laboratorio; en producción se recomienda mover el stack de monitoreo a una instancia separada, para que una falla de la plataforma no deje también ciega a la observabilidad. La infraestructura completa se crea con **Terraform** ([`terraform/`](terraform/)), lo que permite levantarla y destruirla de forma repetible y deja todos los recursos etiquetados desde su creación.

### 4.2 Métricas de infraestructura: exporters, Prometheus y PromQL

La configuración de Prometheus está en [`monitoreo/prometheus/prometheus.yml`](monitoreo/prometheus/prometheus.yml), comentada línea por línea. Define cuatro grupos de *targets*: el propio Prometheus; la EC2 a través de **node_exporter**; las seis plataformas de AndysMotors, con una etiqueta `capa` que distingue lo frontal (web), el negocio (stock, agenda, CRM y pagos) y el proveedor externo; y el balanceador **HAProxy**, que trae su propio exporter.

Una decisión técnica importante fue la red. Prometheus corre en un contenedor, y dentro de un contenedor `localhost` es el propio contenedor, no la máquina. Por eso Prometheus se conecta a la red `demo_andys` del entorno del caso y alcanza a cada plataforma por el nombre de su contenedor (`andys-agenda-api:8083`, por ejemplo). node_exporter, en cambio, corre en la red del host para medir la máquina real y no el contenedor, y Prometheus lo alcanza con `host.docker.internal`. Los datos se guardan 7 días (`retention.time=7d`), lo que cubre la ventana de análisis sin llenar el disco. Los once *targets* quedaron en estado **UP** antes de la simulación.

![Evidencia 01](evidencias/Evidencia%2001%20-%20Targets%20de%20Prometheus%20en%20UP.png)
*Evidencia 01. Los targets de Prometheus en estado UP: las 6 plataformas, HAProxy, node_exporter y el propio Prometheus.*

Las consultas PromQL están documentadas en [`promql/consultas.md`](promql/consultas.md). Cada una aísla una falla distinta. La **latencia p95 por plataforma**, calculada con `histogram_quantile(0.95, sum by (le, servicio) (rate(http_request_duration_seconds_bucket[1m])))`, aísla la base de datos lenta, porque suben a la vez stock, agenda, CRM y pagos. La **latencia p95 del proveedor externo**, sobre `dependencia_request_duration_seconds_bucket{destino="gateway-externo"}`, permite saber si el problema es propio o de un tercero, algo que en el incidente real tomó una hora en aclararse. El **porcentaje de errores 5xx por plataforma** mide la disponibilidad contra el SLO de 99,5 %. Y la **CPU de la EC2**, calculada a partir de `node_cpu_seconds_total{mode="idle"}`, sirve para descartar la infraestructura como causa: durante toda la simulación se mantuvo bajo el 15 %, igual que en el post-mortem.

![Evidencia 02](evidencias/Evidencia%2002%20-%20Consultas%20PromQL.png)
*Evidencia 02. Latencia p95 del proveedor externo de pagos: estable en 0,4 s y, desde las 18:48 (falla `gateway_lento`), cerca de 10 s.*

### 4.3 Instrumentación y logs

Las seis plataformas ya estaban instrumentadas: exponen métricas técnicas y de negocio en formato Prometheus y escriben logs JSON en `/var/log/andysmotors/`. El trabajo de esta etapa fue **recolectar** esa telemetría, que es exactamente lo que faltaba el día del incidente.

Las métricas de negocio se recolectan con Prometheus: `agendamientos_solicitados_total` frente a `agendamientos_confirmados_total`, `oportunidades_creadas_total` frente a `oportunidades_vinculadas_total`, y `pagos_total` por resultado. La comparación entre lo solicitado y lo confirmado es la señal que el post-mortem identificó y que ninguna métrica técnica puede ver, porque durante la falla de Agenda las respuestas eran `201`, rápidas y sin errores.

Los logs se centralizan con el **CloudWatch Agent** ([`cloudwatch-agent/config.json`](cloudwatch-agent/config.json)), que envía los seis archivos al grupo **`/andysmotors/eft`**, un flujo por plataforma. El grupo se creó con Terraform y no con el agente, para que naciera con etiquetas y con una retención de **14 días**, ya que un grupo que "nunca expira" fue un hallazgo de costo en la EP4. Sobre ese grupo se definieron **cinco filtros métricos** que convierten líneas de log en métricas personalizadas del namespace `AndysMotors`: `AgendamientosDescartados` (mensaje *"agendamiento descartado sin persistir"*), `OportunidadesSinCliente`, `PagosLentos` (pagos con `duracion_ms > 2000`, el SLO de latencia), `PagosRechazados` (estado `402`) y `ErroresAplicacion` (nivel `error`). Ninguna se basa en el evento *"escenario de falla modificado"*, porque es una señal de administración del laboratorio y no existiría en un incidente real.

![Evidencia 06](evidencias/Evidencia%2006%20-%20Logs%20centralizados%20en%20CloudWatch.png)
*Evidencia 06. Los seis flujos de log centralizados en el grupo /andysmotors/eft.*

![Evidencia 07](evidencias/Evidencia%2007%20-%20Filtro%20metrico.png)
*Evidencia 07. Los cinco filtros métricos con su patrón: cada línea que calza suma 1 a una métrica personalizada.*

Con estos logs y métricas se construyó el **dashboard unificado de CloudWatch** `AndysMotors-EFT-Incidente`. Reúne el estado de las tres alarmas, las fallas de negocio por minuto, la latencia p95 por plataforma calculada desde los logs con Logs Insights, los agendamientos perdidos por sucursal, la CPU y memoria de la EC2, y una tabla con los últimos eventos críticos. En una sola pantalla se ve el recorrido completo, desde el log de la plataforma hasta la alarma.

![Evidencia 08a](evidencias/Evidencia%2008a%20-%20Dashboard%20unificado%20en%20CloudWatch.png)
![Evidencia 08b](evidencias/Evidencia%2008b%20-%20Dashboard%20unificado%20en%20CloudWatch.png)
*Evidencia 08. Dashboard unificado durante el incidente simulado: alarmas en rojo, fallas de negocio entrando en orden, latencia de pagos sobre 8 s y CPU bajo 15 %.*

### 4.4 Alarmas y notificaciones

Se configuraron tres **alarmas de negocio** en CloudWatch, cada una ligada a una métrica personalizada y conectadas al tópico de Amazon SNS `andysmotors-eft-alertas`, con suscripción por correo confirmada. Todas evalúan períodos de **1 minuto con un solo punto de datos**, porque el objetivo es detectar en minutos y no en horas. También avisan cuando el problema se resuelve (acción OK), lo que permite medir cuánto duró cada falla sin estar mirando una pantalla. Los datos faltantes se tratan como "no infractores", para que la ausencia de eventos no genere falsas alarmas.

La alarma **AndysMotors-EFT-Agenda-Silenciosa** se activa con **1 o más agendamientos descartados por minuto**. El umbral es 1 porque en operación normal este evento vale cero: cualquier descarte significa que un cliente recibió una confirmación falsa, y con un SLO de éxito de negocio de 99 % y un SLA de 98 %, cada agendamiento perdido consume presupuesto de error de forma directa. Por ejemplo, en una jornada con 1.800 solicitudes, el SLA permite perder como máximo 36 en todo el día; el incidente real perdió 486.

La alarma **AndysMotors-EFT-CRM-Oportunidades-Sin-Cliente** usa el mismo criterio: 1 o más oportunidades sin cliente por minuto, porque en operación normal toda oportunidad queda vinculada.

La alarma **AndysMotors-EFT-Pagos-Lentos** se activa con **3 o más pagos sobre 2 segundos en un minuto**. Los 2 segundos corresponden al SLO de latencia p95. Se usa 3 y no 1 para tolerar un pago aislado lento sin despertar a soporte, pero un grupo de pagos lentos en el mismo minuto indica que el p95 ya está en riesgo. En operación normal el proveedor responde en unos 250 ms, por lo que este umbral no se alcanza sin una degradación real.

En la simulación oficial, las tres alarmas se activaron en menos de un minuto y medio desde el inicio de cada falla.

![Evidencia 09](evidencias/Evidencia%2009%20-%20Alarma%20en%20estado%20En%20alarma.png)
*Evidencia 09. Las tres alarmas de negocio en modo alarma durante el incidente simulado, con la hora exacta de cada cambio de estado.*

![Evidencia 10](evidencias/Evidencia%2010%20-%20Correo%20SNS%20recibido.png)
*Evidencia 10. Correo de Amazon SNS recibido por soporte a las 18:34, 40 segundos después de iniciada la falla de Agenda.*

### 4.5 Tiempos de detección: la solución frente al incidente real

La simulación oficial se ejecutó con el script del docente a velocidad x6 (un minuto real equivale a seis minutos del incidente) entre las 18:21:28 y las 19:23 del 7 de diciembre de 2026. La bitácora generada por el script registra la hora real de cada falla, y CloudWatch registra la hora exacta de cada alarma.

| Falla | Inicio (bitácora) | Alarma | Detección con la solución | Incidente real |
|---|---|---|---|---|
| `agenda_silenciosa` | 18:33:28 | 18:34:08 | **40 segundos** | 3 h 08 min (reclamo de sucursal) |
| `gateway_lento` | 18:48:08 | 18:49:28 | **1 min 20 s** | 1 h tratado como ticket P3 |
| `crm_huerfano` | 18:53:08 | 18:54:18 | **1 min 10 s** | No detectado hasta la sala de crisis |
| `db_lenta` y `gateway_rechazos` | 18:42 y 18:56 | Dashboards de Grafana (latencia y % de rechazo en rojo) | **Menos de 1 minuto**, visible en el siguiente refresco | No detectados |

La simulación comprime el reloj del incidente, pero la detección no depende de esa velocidad: las alarmas evalúan períodos reales de 1 minuto y el CloudWatch Agent envía los logs en segundos. Por eso, en un incidente real, el aviso también llegaría en uno o dos minutos. En el reloj del propio incidente, la falla de Agenda habría quedado avisada a las 10:13, mientras que en la realidad se detectó a las 13:20.

La bitácora completa está en [`evidencias/`](evidencias/).

![Evidencia 12](evidencias/Evidencia%2012%20-%20Bitacora%20de%20la%20simulacion.png)
*Evidencia 12. Bitácora del script de simulación con la hora real (UTC) de cada falla. Las horas de Chile son 3 horas menos: la falla de Agenda comenzó a las 18:33:28.*

### 4.6 Los tres dashboards de Grafana

Los dashboards están en [`monitoreo/grafana/dashboards/`](monitoreo/grafana/dashboards/) y se cargan automáticamente al iniciar Grafana. Cada uno tiene al menos tres paneles con distintos tipos de visualización (indicadores, medidores, series de tiempo, barras y torta), títulos que dicen qué se mide, ejes con nombre, unidades y **semaforización basada en los SLO**: verde dentro del SLO, amarillo fuera del SLO pero dentro del SLA, y rojo cuando se incumple lo comprometido.

**Infraestructura**, para el equipo técnico, usa jerga técnica: targets activos, disponibilidad técnica, CPU, memoria y disco de la EC2, latencia p95 por plataforma, errores 5xx, latencia del proveedor externo y tráfico por plataforma. Los umbrales son 99,5 % y 99 % de disponibilidad, y 2 y 3 segundos de latencia. Durante el incidente se ve cómo sube la latencia de las plataformas y del proveedor mientras la CPU sigue tranquila.

![Evidencia 03](evidencias/Evidencia%2003%20-%20Dashboard%20Infraestructura.gif)
*Evidencia 03. Dashboard de Infraestructura reaccionando a la base de datos lenta y al proveedor lento.*

**Negocio**, para la gerencia comercial, usa lenguaje ejecutivo: "Agendamientos que sí quedaron guardados", "Oportunidades visibles para el vendedor", "Pagos rechazados", "Visitas pedidas vs. visitas guardadas", "Visitas perdidas por sucursal" y "Dinero cobrado". Los umbrales son la meta de 99 % y el mínimo comprometido de 98 %, y para los rechazos de pagos se toma la tasa normal de 4 %, con amarillo desde 6 % y rojo desde 10 %. Antes del incidente todo estaba en verde al 100 %; durante el incidente los tres indicadores llegaron a rojo, con 0 % de agendamientos guardados, 0 % de oportunidades visibles y 41,9 % de pagos rechazados.

![Evidencia 04a](evidencias/Evidencia%2004a%20-%20Negocio%20antes%20del%20incidente.png)
*Evidencia 04a. Negocio antes del incidente: todos los indicadores en verde.*

![Evidencia 04](evidencias/Evidencia%2004%20-%20Dashboard%20Negocio.gif)
*Evidencia 04. Negocio durante el incidente: la línea de visitas guardadas cae a cero mientras las pedidas siguen subiendo con el correo de la campaña.*

**Costos y Pérdidas**, para la gerencia general y finanzas, traduce las métricas a pesos con los parámetros de la sección 4.2 del post-mortem. Cada agendamiento no guardado vale CLP 279.720 (margen de CLP 1.332.000 por la conversión de 21 %), cada oportunidad sin cliente vale CLP 186.480 (conversión de 14 %) y cada pago fallido por sobre la tasa normal de 4 % vale el 22 % de abandono por CLP 1.132.200. El dashboard muestra la pérdida acumulada, el ritmo de pérdida por minuto, la pérdida por área y, en la misma pantalla, el costo diario de la observabilidad, para que la gerencia compare ambos de un vistazo.

![Evidencia 05](evidencias/Evidencia%2005%20-%20Dashboard%20Costos%20y%20Perdidas.gif)
*Evidencia 05. Dashboard de Costos y Pérdidas durante el incidente: la pérdida se calcula en pesos minuto a minuto.*

### 4.7 Estrategia FinOps

**Etiquetado.** Se aplicó la taxonomía diseñada en la EP4 desde el propio Terraform, mediante `default_tags` del proveedor de AWS, de modo que ningún recurso puede crearse sin dueño. Cada recurso lleva las claves **Entorno** (Laboratorio), **Responsable** (jose.yovera), **CentroDeCostos** (TI-Observabilidad), **Proyecto** (AndysMotors), **Plataforma** (Transversal) y **Evaluacion** (EFT). El disco de la EC2 no hereda las etiquetas por defecto, por lo que se le asignaron explícitamente; en la EP4 los discos habían sido el gasto más silencioso. La auditoría por CLI con la Resource Groups Tagging API confirmó **8 de 8 recursos etiquetados**: la instancia, su disco, el grupo de seguridad, el grupo de logs, el tópico SNS y las tres alarmas. Los dashboards no aceptan etiquetas en AWS, por lo que se controlan con el prefijo de nombre `AndysMotors-`.

![Evidencia 11](evidencias/Evidencia%2011%20-%20Etiquetas%20de%20los%20recursos.png)
*Evidencia 11. Los 8 recursos de la EFT con su centro de costos y su responsable.*

**Costo de la observabilidad.** Para producción se toma como base el escenario optimizado de la EP4, modelado en AWS Pricing Calculator: **USD 248,78 al mes** en CloudWatch (métricas con dimensión por plataforma, envío por lotes cada 60 segundos, logs en nivel INFO con 30 días de retención, 3 dashboards y 15 alarmas estándar). A eso se suma una instancia t3.medium dedicada a Prometheus y Grafana, de unos USD 32 al mes con su disco. El total es de unos **USD 281 al mes, cerca de CLP 267.000 mensuales y CLP 3,2 millones al año** (tipo de cambio de referencia de CLP 950). El dashboard de Costos y Pérdidas muestra la parte de CloudWatch, CLP 7.878 al día, que es el componente que crece con cada sucursal; la instancia de monitoreo es un costo fijo.

**Pérdida evitable.** Con detección en menos de dos minutos, la pérdida ya no depende de las 4 horas y 38 minutos del incidente, sino del tiempo que tome mitigar. Suponiendo de forma conservadora 30 minutos entre el aviso y la mitigación de cada falla, más el minuto de detección, cada falla habría durado 31 minutos en vez de su ventana real. Agenda habría perdido 31 de 278 minutos, es decir, cerca de CLP 8,5 millones en vez de 76,1 millones. El CRM, 31 de 145 minutos: unos CLP 2,6 millones en vez de 12,1 millones. Pagos, 31 de 160 minutos: unos CLP 10,3 millones en vez de 53,2 millones. Sumando los costos operativos proporcionales (compensaciones, recontacto y sala de crisis), la pérdida total habría sido cercana a **CLP 23,6 millones en lugar de CLP 154,8 millones**. La pérdida evitada en un solo incidente es de unos **CLP 131 millones**.

**Relación costo-beneficio.** El costo anual de la observabilidad (CLP 3,2 millones) equivale a menos de **6 minutos** del ritmo de pérdida del incidente real (CLP 154,8 millones en 278 minutos, cerca de CLP 557.000 por minuto). Evitar un solo incidente como este paga la observabilidad durante **unos 41 años**, y el impacto directo total del incidente pagaría más de 48 años de la solución. Dicho de otra forma, la observabilidad no es un gasto de TI: es un seguro cuya prima anual equivale a menos de seis minutos de una falla en día de campaña.

## 5. Conclusiones

El incidente INC-2026-1114 no ocurrió por falta de datos. Las aplicaciones ya emitían las métricas y los logs que delataban cada falla, pero nadie los recolectaba, y la única vigilancia activa era una alarma de CPU sobre el 80 % que nunca tenía por qué dispararse. La simulación lo confirmó: durante todo el incidente reproducido, la CPU de la instancia no superó el 15 %. Mirar la infraestructura era necesario, pero no suficiente.

La solución implementada corrige esa ceguera integrando tres tipos de monitoreo que se complementan. El monitoreo de **infraestructura** (node_exporter y métricas RED) dice qué componente se degradó y si el problema es propio o del proveedor. El monitoreo de **aplicación y negocio** (métricas de negocio en Prometheus y logs procesados en CloudWatch) dice si el cliente está recibiendo lo que pidió. Y el monitoreo de **costos** dice cuánto dinero se pierde por minuto y cuánto cuesta evitarlo. La correlación entre los tres es lo que permite actuar: un aumento de latencia en Infraestructura se entiende como urgente cuando el dashboard de Costos muestra que, en ese mismo minuto, se están perdiendo millones de pesos en reservas no pagadas.

El modelo propuesto habría detectado el problema de forma temprana. En la reproducción del incidente, la falla de Agenda se detectó en **40 segundos**, el proveedor lento en 1 minuto y 20 segundos, y el CRM sin clientes en 1 minuto y 10 segundos, frente a las **3 horas y 8 minutos** del incidente real. El aviso llegó por correo a soporte sin que nadie estuviera mirando una pantalla, y con el nombre exacto de lo que fallaba. En términos financieros, la solución cuesta unos CLP 3,2 millones al año y habría evitado cerca de CLP 131 millones en un solo incidente.

Como mejoras futuras se recomienda mover el stack de monitoreo a una instancia separada, agregar una alarma sobre la tasa de rechazo de pagos medida como porcentaje en vez de como conteo, y complementar estas acciones técnicas con las acciones de proceso del post-mortem (AC-8 a AC-10): no desplegar en días de campaña, mover los reportes a una réplica de lectura y probar la persistencia real en cada despliegue. La observabilidad avisa a tiempo; los procesos evitan que la falla llegue a producción.

---

## 6. Cómo reproducir esta solución

```
eft/
├── README.md               → este informe
├── terraform/              → EC2, firewall, etiquetas, logs, filtros, alarmas, SNS y dashboard unificado
├── monitoreo/
│   ├── docker-compose.yml  → Prometheus, node_exporter y Grafana
│   ├── prometheus/         → prometheus.yml comentado
│   └── grafana/            → conexión a Prometheus y los 3 dashboards
├── cloudwatch-agent/       → configuración que envía los 6 logs
├── promql/                 → consultas PromQL explicadas
└── evidencias/             → capturas, GIF y bitácora de la simulación
```

1. En `terraform/`, copiar `terraform.tfvars.example` como `terraform.tfvars`, completar la IP propia y el correo, y ejecutar `terraform init` y `terraform apply`. Confirmar la suscripción de SNS desde el correo.
2. En la EC2, clonar este repositorio, entrar a `eft/monitoreo` y ejecutar `docker compose up -d`. Verificar en `http://<IP>:9090/targets` que todo esté en UP.
3. Iniciar el CloudWatch Agent con `eft/cloudwatch-agent/config.json`.
4. Simular el incidente desde el repositorio del docente: `python3 scripts/simular_incidente.py` (o `--velocidad 12` para una prueba de 31 minutos).
5. Al terminar, ejecutar `terraform destroy` desde `terraform/`.

---

*Repositorio de las evaluaciones anteriores: [EP1](../ep1/README.md) · [EP2](../ep2/README.md) · [EP3](../ep3/README.md) · [EP4](../ep4/README.md).*
