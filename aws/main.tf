# ==========================================
# DATA SOURCES
# ==========================================

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {}


# ==========================================
# 1. VPC
# ==========================================

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}


# ==========================================
# 2. PUBLIC SUBNETS
# ==========================================

resource "aws_subnet" "public" {
  count = 2

  vpc_id = aws_vpc.main.id

  cidr_block = cidrsubnet(
    var.vpc_cidr,
    8,
    count.index + 1
  )

  availability_zone = (
    data.aws_availability_zones.available.names[count.index]
  )

  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-${count.index + 1}"
  }
}


# ==========================================
# 3. PRIVATE SUBNETS
# ==========================================

resource "aws_subnet" "private" {
  count = 2

  vpc_id = aws_vpc.main.id

  cidr_block = cidrsubnet(
    var.vpc_cidr,
    8,
    count.index + 11
  )

  availability_zone = (
    data.aws_availability_zones.available.names[count.index]
  )

  tags = {
    Name = "${var.project_name}-private-${count.index + 1}"
  }
}


# ==========================================
# 4. INTERNET GATEWAY
# ==========================================

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-igw"
  }
}


# ==========================================
# 5. PUBLIC ROUTE TABLE
# ==========================================

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count = 2

  subnet_id = aws_subnet.public[count.index].id

  route_table_id = aws_route_table.public.id
}


# ==========================================
# 6. NAT GATEWAY
# ==========================================

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "${var.project_name}-nat-eip"
  }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id

  depends_on = [
    aws_internet_gateway.main
  ]

  tags = {
    Name = "${var.project_name}-nat"
  }
}


# ==========================================
# 7. PRIVATE ROUTE TABLE
# ==========================================

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

  tags = {
    Name = "${var.project_name}-private-rt"
  }
}

resource "aws_route_table_association" "private" {
  count = 2

  subnet_id = aws_subnet.private[count.index].id

  route_table_id = aws_route_table.private.id
}


# ==========================================
# 8. ALB SECURITY GROUP
# ==========================================

resource "aws_security_group" "alb" {
  name   = "${var.project_name}-alb-sg"
  vpc_id = aws_vpc.main.id

  ingress {
    description = "HTTP from approved IP"

    from_port = 80
    to_port   = 80
    protocol  = "tcp"

    cidr_blocks = [var.admin_cidr]
  }

  egress {
    from_port = 0
    to_port   = 0
    protocol  = "-1"

    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-alb-sg"
  }
}


# ==========================================
# 9. ECS SECURITY GROUP
# ==========================================

resource "aws_security_group" "ecs" {
  name   = "${var.project_name}-ecs-sg"
  vpc_id = aws_vpc.main.id

  ingress {
    description = "Application traffic from ALB"

    from_port = var.container_port
    to_port   = var.container_port
    protocol  = "tcp"

    security_groups = [
      aws_security_group.alb.id
    ]
  }

  egress {
    from_port = 0
    to_port   = 0
    protocol  = "-1"

    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-ecs-sg"
  }
}


# ==========================================
# 10. ECR REPOSITORY
# ==========================================

resource "aws_ecr_repository" "app" {
  name = "${var.project_name}-app"

  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = "${var.project_name}-ecr"
  }
}


# ==========================================
# 11. KMS KEY
# ==========================================

resource "aws_kms_key" "app" {
  description = "Capstone 05 application encryption"

  deletion_window_in_days = 7

  enable_key_rotation = true

  tags = {
    Name = "${var.project_name}-kms"
  }
}

resource "aws_kms_alias" "app" {
  name = "alias/${var.project_name}-app"

  target_key_id = aws_kms_key.app.key_id
}


# ==========================================
# 12. S3 BUCKET
# ==========================================

resource "aws_s3_bucket" "secrets" {
  bucket_prefix = "${var.project_name}-secrets-"

  tags = {
    Name = "${var.project_name}-secrets"
  }
}


# ==========================================
# 13. BLOCK PUBLIC ACCESS
# ==========================================

resource "aws_s3_bucket_public_access_block" "secrets" {
  bucket = aws_s3_bucket.secrets.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}


# ==========================================
# 14. S3 VERSIONING
# ==========================================

resource "aws_s3_bucket_versioning" "secrets" {
  bucket = aws_s3_bucket.secrets.id

  versioning_configuration {
    status = "Enabled"
  }
}


# ==========================================
# 15. S3 KMS ENCRYPTION
# ==========================================

resource "aws_s3_bucket_server_side_encryption_configuration" "secrets" {
  bucket = aws_s3_bucket.secrets.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"

      kms_master_key_id = aws_kms_key.app.arn
    }
  }
}


# ==========================================
# 16. ECS TRUST POLICY
# ==========================================

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type = "Service"

      identifiers = [
        "ecs-tasks.amazonaws.com"
      ]
    }
  }
}


# ==========================================
# 17. ECS EXECUTION ROLE
# ==========================================

resource "aws_iam_role" "execution" {
  name = "${var.project_name}-execution-role"

  assume_role_policy = (
    data.aws_iam_policy_document.ecs_assume.json
  )
}

resource "aws_iam_role_policy_attachment" "execution" {
  role = aws_iam_role.execution.name

  policy_arn = (
    "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
  )
}


# ==========================================
# 18. ECS TASK ROLE
# ==========================================

resource "aws_iam_role" "task" {
  name = "${var.project_name}-task-role"

  assume_role_policy = (
    data.aws_iam_policy_document.ecs_assume.json
  )
}


# ==========================================
# 19. ECS TASK SECRET PERMISSIONS
# ==========================================

resource "aws_iam_role_policy" "task_secrets" {
  name = "read-app-secret"

  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = [
          "s3:GetObject"
        ]

        Resource = (
          "${aws_s3_bucket.secrets.arn}/secrets/*"
        )
      },
      {
        Effect = "Allow"

        Action = [
          "kms:Decrypt"
        ]

        Resource = aws_kms_key.app.arn
      }
    ]
  })
}


# ==========================================
# 20. OPERATOR ROLE
# ==========================================

resource "aws_iam_role" "operator" {
  name = "${var.project_name}-operator"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          AWS = (
            "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
          )
        }

        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "operator" {
  name = "operator-ecs-access"

  role = aws_iam_role.operator.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = [
          "ecs:DescribeServices",
          "ecs:ListTasks",
          "ecs:DescribeTasks",
          "ecs:UpdateService"
        ]

        Resource = "*"
      }
    ]
  })
}


# ==========================================
# 21. CLOUDWATCH LOG GROUP
# ==========================================

resource "aws_cloudwatch_log_group" "ecs" {
  name = "/ecs/${var.project_name}"

  retention_in_days = 7
}


# ==========================================
# 22. ECS CLUSTER
# ==========================================

resource "aws_ecs_cluster" "main" {
  name = "${var.project_name}-cluster"
}


# ==========================================
# 23. ECS TASK DEFINITION
# ==========================================

resource "aws_ecs_task_definition" "app" {
  count = var.enable_workload ? 1 : 0

  family = "${var.project_name}-task"

  network_mode = "awsvpc"

  requires_compatibilities = [
    "FARGATE"
  ]

  cpu    = "256"
  memory = "512"

  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = aws_iam_role.task.arn

  container_definitions = jsonencode([
    {
      name = "app"

      image = (
        "${aws_ecr_repository.app.repository_url}@${var.image_digest}"
      )

      essential = true

      portMappings = [
        {
          containerPort = var.container_port
          protocol      = "tcp"
        }
      ]

      environment = [
        {
          name = "TOKEN_KEY_SOURCE"

          value = (
            "s3://${aws_s3_bucket.secrets.id}/secrets/token-key.json"
          )
        },
        {
          name  = "TOKEN_KEY_RELOAD_SECONDS"
          value = tostring(var.token_reload_seconds)
        },
        {
          name  = "TOKEN_KEY_GRACE_SECONDS"
          value = "300"
        },
        {
          name  = "CLOUD"
          value = "aws"
        },
        {
          name  = "REGION"
          value = var.aws_region
        },
        {
          name  = "LOG_FORMAT"
          value = "json"
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"

        options = {
          awslogs-group = (
            aws_cloudwatch_log_group.ecs.name
          )

          awslogs-region = var.aws_region

          awslogs-stream-prefix = "app"
        }
      }
    }
  ])

  lifecycle {
    precondition {
      condition = (
        !var.enable_workload || var.image_digest != ""
      )

      error_message = "Provide the ECR image digest."
    }
  }
}


# ==========================================
# 24. APPLICATION LOAD BALANCER
# ==========================================

resource "aws_lb" "app" {
  count = var.enable_workload ? 1 : 0

  name = "${var.project_name}-alb"

  internal = false

  load_balancer_type = "application"

  security_groups = [
    aws_security_group.alb.id
  ]

  subnets = aws_subnet.public[*].id
}


# ==========================================
# 25. TARGET GROUP
# ==========================================

resource "aws_lb_target_group" "app" {
  count = var.enable_workload ? 1 : 0

  name = "${var.project_name}-tg"

  port = var.container_port

  protocol = "HTTP"

  target_type = "ip"

  vpc_id = aws_vpc.main.id

  health_check {
    path = "/health"

    matcher = "200"

    interval = 30
  }
}


# ==========================================
# 26. HTTPS LISTENER
# ==========================================

resource "aws_lb_listener" "http" {
  count = var.enable_workload ? 1 : 0

  load_balancer_arn = aws_lb.app[0].arn

  port     = 80
  protocol = "HTTP"

  default_action {
    type = "forward"

    target_group_arn = aws_lb_target_group.app[0].arn
  }
}


# ==========================================
# 27. ECS FARGATE SERVICE
# ==========================================

resource "aws_ecs_service" "app" {
  count = var.enable_workload ? 1 : 0

  name = "${var.project_name}-service"

  cluster = aws_ecs_cluster.main.id

  task_definition = aws_ecs_task_definition.app[0].arn

  desired_count = 2

  launch_type = "FARGATE"

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets = aws_subnet.private[*].id

    security_groups = [
      aws_security_group.ecs.id
    ]

    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = (
      aws_lb_target_group.app[0].arn
    )

    container_name = "app"

    container_port = var.container_port
  }

  depends_on = [
    aws_lb_listener.http
  ]
}


# ==========================================
# 28. SNS TOPIC
# ==========================================

resource "aws_sns_topic" "alerts" {
  name = "${var.project_name}-alerts"
}


# ==========================================
# 29. SNS EMAIL SUBSCRIPTION
# ==========================================

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn

  protocol = "email"

  endpoint = var.alert_email
}


# ==========================================
# 30. CLOUDWATCH ALARM
# ==========================================

resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  count = var.enable_workload ? 1 : 0

  alarm_name = "${var.project_name}-unhealthy"

  comparison_operator = (
    "GreaterThanOrEqualToThreshold"
  )

  evaluation_periods = 1

  metric_name = "UnHealthyHostCount"

  namespace = "AWS/ApplicationELB"

  period = 60

  statistic = "Maximum"

  threshold = 1

  dimensions = {
    LoadBalancer = aws_lb.app[0].arn_suffix

    TargetGroup = aws_lb_target_group.app[0].arn_suffix
  }

  alarm_actions = [
    aws_sns_topic.alerts.arn
  ]
}


# ==========================================
# 31. EVENTBRIDGE IAM CHANGE RULE
# ==========================================

resource "aws_cloudwatch_event_rule" "iam_changes" {
  name = "${var.project_name}-iam-changes"

  event_pattern = jsonencode({
    source = ["aws.iam"]

    "detail-type" = [
      "AWS API Call via CloudTrail"
    ]

    detail = {
      eventSource = [
        "iam.amazonaws.com"
      ]

      eventName = [
        "CreateRole",
        "DeleteRole",
        "AttachRolePolicy",
        "PutRolePolicy",
        "UpdateAssumeRolePolicy"
      ]
    }
  })
}


# ==========================================
# 32. EVENTBRIDGE TARGET
# ==========================================

resource "aws_cloudwatch_event_target" "iam_alert" {
  rule = aws_cloudwatch_event_rule.iam_changes.name

  arn = aws_sns_topic.alerts.arn
}


# ==========================================
# 33. SNS POLICY FOR EVENTBRIDGE
# ==========================================

resource "aws_sns_topic_policy" "eventbridge" {
  arn = aws_sns_topic.alerts.arn

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "events.amazonaws.com"
        }

        Action = "sns:Publish"

        Resource = aws_sns_topic.alerts.arn
      }
    ]
  })
}


# ==========================================
# 34. AWS BUDGET
# ==========================================

resource "aws_budgets_budget" "monthly" {
  name = "${var.project_name}-budget"

  budget_type = "COST"

  limit_amount = tostring(var.budget_usd)

  limit_unit = "USD"

  time_unit = "MONTHLY"

  dynamic "notification" {
    for_each = [50, 80, 100]

    content {
      comparison_operator = "GREATER_THAN"

      threshold = notification.value

      threshold_type = "PERCENTAGE"

      notification_type = "ACTUAL"

      subscriber_email_addresses = [
        var.alert_email
      ]
    }
  }
}


# ==========================================
# 36. KEY ROTATION LAMBDA CODE (inline)
# ==========================================

data "archive_file" "rotate_key_zip" {
  type        = "zip"
  output_path = "${path.module}/rotate_key.zip"

  source {
    filename = "rotate_key.py"
    content  = <<-PY
      import json, os, secrets, boto3

      s3 = boto3.client("s3")
      BUCKET = os.environ["BUCKET"]
      OBJECT_KEY = os.environ["OBJECT_KEY"]

      def handler(event, context):
          raw = s3.get_object(Bucket=BUCKET, Key=OBJECT_KEY)["Body"].read().decode()
          try:
              data = json.loads(raw)
          except ValueError:
              data = {"active": "k1", "keys": {"k1": raw.strip()}}

          old = [k for k in data["keys"] if k != data["active"]]
          if old:
              for k in old:
                  del data["keys"][k]
              action = "retired " + ",".join(old)
          else:
              n = max(int(k[1:]) for k in data["keys"]) + 1
              new = "k" + str(n)
              data["keys"][new] = secrets.token_urlsafe(32)
              data["active"] = new
              action = "added " + new

          s3.put_object(Bucket=BUCKET, Key=OBJECT_KEY, Body=json.dumps(data))
          result = {"action": action, "active": data["active"], "key_ids": list(data["keys"])}
          print(json.dumps(result))
          return result
    PY
  }
}


# ==========================================
# 37. KEY ROTATION LAMBDA ROLE
# ==========================================

resource "aws_iam_role" "rotate_key" {
  name = "${var.project_name}-key-rotation-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
        Action    = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "rotate_key" {
  name = "rotate-token-key"
  role = aws_iam_role.rotate_key.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${aws_s3_bucket.secrets.arn}/secrets/token-key.json"
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource = aws_kms_key.app.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "*"
      }
    ]
  })
}


# ==========================================
# 38. KEY ROTATION LAMBDA FUNCTION
# ==========================================

resource "aws_lambda_function" "rotate_key" {
  function_name    = "${var.project_name}-key-rotation"
  role             = aws_iam_role.rotate_key.arn
  runtime          = "python3.12"
  handler          = "rotate_key.handler"
  filename         = data.archive_file.rotate_key_zip.output_path
  source_code_hash = data.archive_file.rotate_key_zip.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      BUCKET     = aws_s3_bucket.secrets.id
      OBJECT_KEY = "secrets/token-key.json"
    }
  }
}


# ==========================================
# 39. EVENTBRIDGE ROTATION SCHEDULE
# ==========================================

resource "aws_cloudwatch_event_rule" "rotate_key" {
  name                = "${var.project_name}-key-rotation-schedule"
  description         = "Rotate token signing key automatically"
  schedule_expression = "rate(15 days)"
}

resource "aws_cloudwatch_event_target" "rotate_key" {
  rule = aws_cloudwatch_event_rule.rotate_key.name
  arn  = aws_lambda_function.rotate_key.arn
}

resource "aws_lambda_permission" "rotate_key" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.rotate_key.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.rotate_key.arn
}


# ==========================================
# 35. OUTPUTS
# ==========================================

output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  value = aws_subnet.private[*].id
}

output "ecr_repository" {
  value = aws_ecr_repository.app.repository_url
}

output "ecs_cluster" {
  value = aws_ecs_cluster.main.name
}

output "s3_bucket" {
  value = aws_s3_bucket.secrets.id
}

output "kms_key_arn" {
  value = aws_kms_key.app.arn
}

output "alb_dns" {
  value = try(
    aws_lb.app[0].dns_name,
    "Not deployed yet"
  )
}

output "operator_role_arn" {
  value = aws_iam_role.operator.arn
}