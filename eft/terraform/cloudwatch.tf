# =============================================================================
# CloudWatch: logs centralizados, métricas de negocio, alarmas con SNS y el
# dashboard unificado del incidente (acciones AC-4 y AC-5 del post-mortem).
# =============================================================================

locals {
  log_group = "/andysmotors/eft"
  namespace = "AndysMotors"
}

# -----------------------------------------------------------------------------
# Log Group: lo crea Terraform (no el agente) para que nazca con etiquetas y
# con retención. Un grupo que "nunca expira" fue un hallazgo de costo en la EP4.
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "plataformas" {
  name              = local.log_group
  retention_in_days = 14
}

# -----------------------------------------------------------------------------
# Filtros métricos: cada línea de log que calza con el patrón suma 1 a una
# métrica personalizada del namespace AndysMotors. Así un log se vuelve número.
# -----------------------------------------------------------------------------

# Agenda respondió 201 al cliente, pero no guardó nada (la falla central)
resource "aws_cloudwatch_log_metric_filter" "agendamientos_descartados" {
  name           = "AgendamientosDescartados"
  log_group_name = aws_cloudwatch_log_group.plataformas.name
  pattern        = "{ $.mensaje = \"agendamiento descartado sin persistir\" }"

  metric_transformation {
    name          = "AgendamientosDescartados"
    namespace     = local.namespace
    value         = "1"
    default_value = "0"
  }
}

# CRM creó una oportunidad sin cliente: el vendedor no la ve
resource "aws_cloudwatch_log_metric_filter" "oportunidades_sin_cliente" {
  name           = "OportunidadesSinCliente"
  log_group_name = aws_cloudwatch_log_group.plataformas.name
  pattern        = "{ $.mensaje = \"oportunidad creada sin cliente asociado\" }"

  metric_transformation {
    name          = "OportunidadesSinCliente"
    namespace     = local.namespace
    value         = "1"
    default_value = "0"
  }
}

# Pagos que tardaron más de 2 s: superan el SLO de latencia (p95 <= 2 s)
resource "aws_cloudwatch_log_metric_filter" "pagos_lentos" {
  name           = "PagosLentos"
  log_group_name = aws_cloudwatch_log_group.plataformas.name
  pattern        = "{ $.servicio = \"pagos\" && $.duracion_ms > 2000 }"

  metric_transformation {
    name          = "PagosLentos"
    namespace     = local.namespace
    value         = "1"
    default_value = "0"
  }
}

# Pagos rechazados (HTTP 402): el antifraude del proveedor
resource "aws_cloudwatch_log_metric_filter" "pagos_rechazados" {
  name           = "PagosRechazados"
  log_group_name = aws_cloudwatch_log_group.plataformas.name
  pattern        = "{ $.servicio = \"pagos\" && $.status = 402 }"

  metric_transformation {
    name          = "PagosRechazados"
    namespace     = local.namespace
    value         = "1"
    default_value = "0"
  }
}

# Cualquier error de aplicación (timeouts, proveedor caído, BD)
resource "aws_cloudwatch_log_metric_filter" "errores_aplicacion" {
  name           = "ErroresAplicacion"
  log_group_name = aws_cloudwatch_log_group.plataformas.name
  pattern        = "{ $.nivel = \"error\" }"

  metric_transformation {
    name          = "ErroresAplicacion"
    namespace     = local.namespace
    value         = "1"
    default_value = "0"
  }
}

# -----------------------------------------------------------------------------
# SNS: el canal que avisa a soporte por correo
# -----------------------------------------------------------------------------
resource "aws_sns_topic" "alertas" {
  name = "andysmotors-eft-alertas"
}

resource "aws_sns_topic_subscription" "correo" {
  topic_arn = aws_sns_topic.alertas.arn
  protocol  = "email"
  endpoint  = var.email_alertas
}

# -----------------------------------------------------------------------------
# Alarmas de NEGOCIO sobre las métricas personalizadas.
# Período de 1 minuto y 1 punto de datos: detectar en minutos, no en horas.
# En operación normal estos eventos valen 0, así que 1 ya es una anomalía.
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "agenda_silenciosa" {
  alarm_name          = "AndysMotors-EFT-Agenda-Silenciosa"
  alarm_description   = "Agenda confirma visitas que no guarda. SLO de exito de negocio >= 99%: cualquier descarte lo rompe."
  namespace           = local.namespace
  metric_name         = aws_cloudwatch_log_metric_filter.agendamientos_descartados.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alertas.arn]
  ok_actions          = [aws_sns_topic.alertas.arn]
}

resource "aws_cloudwatch_metric_alarm" "crm_huerfano" {
  alarm_name          = "AndysMotors-EFT-CRM-Oportunidades-Sin-Cliente"
  alarm_description   = "Oportunidades sin cliente asociado: los vendedores no ven a sus clientes."
  namespace           = local.namespace
  metric_name         = aws_cloudwatch_log_metric_filter.oportunidades_sin_cliente.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alertas.arn]
  ok_actions          = [aws_sns_topic.alertas.arn]
}

resource "aws_cloudwatch_metric_alarm" "pagos_lentos" {
  alarm_name          = "AndysMotors-EFT-Pagos-Lentos"
  alarm_description   = "3 o mas pagos sobre 2 s en un minuto: se incumple el SLO de latencia (p95 <= 2 s)."
  namespace           = local.namespace
  metric_name         = aws_cloudwatch_log_metric_filter.pagos_lentos.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alertas.arn]
  ok_actions          = [aws_sns_topic.alertas.arn]
}

# -----------------------------------------------------------------------------
# Dashboard unificado del incidente (los dashboards no aceptan etiquetas:
# se controlan con el prefijo de nombre AndysMotors-)
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_dashboard" "unificado" {
  dashboard_name = "AndysMotors-EFT-Incidente"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = {
          markdown = "# AndysMotors · Dashboard unificado del incidente\nLogs de las 6 plataformas en **/andysmotors/eft**, convertidos en métricas de negocio y alarmas que avisan a soporte por SNS."
        }
      },
      {
        type = "alarm", x = 0, y = 2, width = 24, height = 3
        properties = {
          title = "Estado de las alarmas de negocio"
          alarms = [
            aws_cloudwatch_metric_alarm.agenda_silenciosa.arn,
            aws_cloudwatch_metric_alarm.crm_huerfano.arn,
            aws_cloudwatch_metric_alarm.pagos_lentos.arn
          ]
        }
      },
      {
        type = "metric", x = 0, y = 5, width = 12, height = 7
        properties = {
          title   = "Fallas de negocio detectadas en los logs (eventos por minuto)"
          region  = "us-east-1"
          view    = "timeSeries"
          stat    = "Sum"
          period  = 60
          metrics = [
            [local.namespace, "AgendamientosDescartados", { label = "Agendamientos descartados" }],
            [local.namespace, "OportunidadesSinCliente", { label = "Oportunidades sin cliente" }],
            [local.namespace, "PagosRechazados", { label = "Pagos rechazados" }],
            [local.namespace, "PagosLentos", { label = "Pagos sobre 2 s" }],
            [local.namespace, "ErroresAplicacion", { label = "Errores de aplicación" }]
          ]
          yAxis = { left = { label = "Eventos por minuto", min = 0 } }
        }
      },
      {
        type = "log", x = 12, y = 5, width = 12, height = 7
        properties = {
          title  = "Latencia p95 por plataforma (ms)"
          region = "us-east-1"
          view   = "timeSeries"
          query  = "SOURCE '${local.log_group}' | filter mensaje = 'peticion atendida' | stats pct(duracion_ms, 95) as p95_ms by bin(1m), servicio"
        }
      },
      {
        type = "log", x = 0, y = 12, width = 12, height = 7
        properties = {
          title  = "Agendamientos perdidos por sucursal"
          region = "us-east-1"
          view   = "bar"
          query  = "SOURCE '${local.log_group}' | filter mensaje = 'agendamiento descartado sin persistir' | stats count(*) as perdidos by sucursal | sort perdidos desc"
        }
      },
      {
        type = "metric", x = 12, y = 12, width = 12, height = 7
        properties = {
          title   = "Infraestructura: CPU y memoria de la EC2 (%)"
          region  = "us-east-1"
          view    = "timeSeries"
          stat    = "Average"
          period  = 60
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.eft.id, { label = "CPU %" }],
            ["CWAgent", "mem_used_percent", "InstanceId", aws_instance.eft.id, { label = "Memoria %" }]
          ]
          yAxis = { left = { label = "Porcentaje", min = 0, max = 100 } }
        }
      },
      {
        type = "log", x = 0, y = 19, width = 24, height = 7
        properties = {
          title  = "Últimos eventos críticos (warn y error)"
          region = "us-east-1"
          view   = "table"
          query  = "SOURCE '${local.log_group}' | fields @timestamp, servicio, nivel, mensaje, sucursal, status, duracion_ms | filter nivel in ['warn', 'error'] and mensaje != 'escenario de falla modificado' | sort @timestamp desc | limit 50"
        }
      }
    ]
  })
}

output "sns_topic" {
  value = aws_sns_topic.alertas.arn
}
