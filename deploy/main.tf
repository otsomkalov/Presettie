terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">=5.15.0"
    }
  }
}

provider "azurerm" {
  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}

locals {
  tags = {
    env  = var.env
    name = "presettie"
  }
}

resource "azurerm_resource_group" "rg-presettie" {
  name     = "rg-presettie-${var.env}"
  location = "France Central"

  tags = local.tags
}

resource "azurerm_log_analytics_workspace" "appi-ws-presettie" {
  name                = "appi-ws-presettie-${var.env}"
  location            = azurerm_resource_group.rg-presettie.location
  resource_group_name = azurerm_resource_group.rg-presettie.name

  sku               = "PerGB2018"
  retention_in_days = 30

  tags = local.tags
}

resource "azurerm_application_insights" "appi-presettie" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location
  workspace_id        = azurerm_log_analytics_workspace.appi-ws-presettie.id

  name             = "appi-presettie-${var.env}"
  application_type = "web"
}

resource "azurerm_storage_account" "st-presettie" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  name                     = "stpresettie${var.env}"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  tags = local.tags
}

resource "azurerm_storage_container" "stc-bot-deployments-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "bot-deployments"
}

resource "azurerm_storage_container" "stc-api-deployments-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "api-deployments"
}

resource "azurerm_storage_container" "stc-generator-deployments-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "generator-deployments"
}

resource "azurerm_storage_container" "stc-terraform" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "terraform"
}

resource "azurerm_storage_queue" "stq-bot-requests-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "bot-requests"
}

resource "azurerm_storage_queue" "stq-api-requests-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "api-requests"
}

resource "azurerm_storage_queue" "stq-bot-notifications-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  name = "notifications"
}

# Identity

resource "azurerm_user_assigned_identity" "ui-ado-pipeline" {
  location            = azurerm_resource_group.rg-presettie.location
  name                = "ui-ado-pipeline-presettie-${var.env}"
  resource_group_name = azurerm_resource_group.rg-presettie.name
}

resource "azurerm_role_assignment" "ra-ui-ado-pipeline-blob-access" {
  scope                = azurerm_storage_account.st-presettie.id
  principal_id         = azurerm_user_assigned_identity.ui-ado-pipeline.principal_id
  role_definition_name = "Storage Blob Data Contributor"
}

# App Service

resource "azurerm_service_plan" "asp-api-presettie" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  name     = "asp-api-presettie-${var.env}"
  os_type  = "Linux"
  sku_name = "FC1"

  tags = local.tags
}

resource "azurerm_service_plan" "asp-bot-presettie" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  name     = "asp-bot-presettie-${var.env}"
  os_type  = "Linux"
  sku_name = "FC1"

  tags = local.tags
}

resource "azurerm_service_plan" "asp-generator-presettie" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  name     = "asp-generator-presettie-${var.env}"
  os_type  = "Linux"
  sku_name = "FC1"

  tags = local.tags
}

resource "azurerm_function_app_flex_consumption" "func-presettie-api" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  service_plan_id = azurerm_service_plan.asp-api-presettie.id

  name = "func-presettie-api-${var.env}"

  runtime_name    = "dotnet-isolated"
  runtime_version = "10.0"

  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.st-presettie.primary_access_key
  storage_container_endpoint  = "${azurerm_storage_account.st-presettie.primary_blob_endpoint}${azurerm_storage_container.stc-api-deployments-presettie.name}"
  storage_container_type      = "blobContainer"

  instance_memory_in_mb  = 512
  maximum_instance_count = 10

  identity {
    type = "SystemAssigned"
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.appi-presettie.connection_string

    cors {
      allowed_origins = [var.web-url]
    }
  }

  auth_settings_v2 {
    auth_enabled           = true
    require_authentication = true

    unauthenticated_action = "Return401"
    default_provider       = "keycloak"

    excluded_paths = [
      "/oauth/music-platform/callback"
    ]

    custom_oidc_v2 {
      name                          = "keycloak"
      client_id                     = var.oauth-keycloak-api-client-id
      openid_configuration_endpoint = var.oauth-keycloak-api-configuration-endpoint
    }

    login {
      token_store_enabled = true
    }
  }

  app_settings = merge(
    {
      KEYCLOAK_PROVIDER_AUTHENTICATION_SECRET = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.kvs-oauth-api-keycloak-client-secret.versionless_id})"

      KeyVaultName = azurerm_key_vault.kv-presettie.name

      Resources__DefaultLang = var.resources-default-lang
      Database__Name         = var.database-name
      Storage__QueueName     = azurerm_storage_queue.stq-bot-requests-presettie.name

      OAuth__ReturnUri                      = var.oauth-api-return-uri
      OAuth__Spotify__ClientId              = var.oauth-spotify-client-id
      OAuth__Spotify__RedirectUri           = var.oauth-spotify-redirect-uri
      OAuth__Spotify__AuthorizationEndpoint = var.oauth-spotify-authorization-endpoint
      OAuth__Spotify__TokenEndpoint         = var.oauth-spotify-token-endpoint

      "Logging__LogLevel__Microsoft.Hosting" = "Warning"
    },
    {
      for idx, scope in var.oauth-spotify-scope : "OAuth__Spotify__Scope__${idx}" => scope
    }
  )

  tags = local.tags
}

data "azurerm_function_app_host_keys" "func-presettie-api-key" {
  name                = azurerm_function_app_flex_consumption.func-presettie-api.name
  resource_group_name = azurerm_resource_group.rg-presettie.name
}

resource "azurerm_function_app_flex_consumption" "func-presettie-bot" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  service_plan_id = azurerm_service_plan.asp-bot-presettie.id

  name = "func-presettie-bot-${var.env}"

  runtime_name    = "dotnet-isolated"
  runtime_version = "10.0"

  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.st-presettie.primary_access_key
  storage_container_endpoint  = "${azurerm_storage_account.st-presettie.primary_blob_endpoint}${azurerm_storage_container.stc-bot-deployments-presettie.name}"
  storage_container_type      = "blobContainer"

  instance_memory_in_mb  = 512
  maximum_instance_count = 10

  identity {
    type = "SystemAssigned"
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.appi-presettie.connection_string
  }

  app_settings = merge(
    {
      GeneratorSchedule = var.generator-schedule
      KeyVaultName      = azurerm_key_vault.kv-presettie.name

      Resources__DefaultLang = var.resources-default-lang

      Database__Name = var.database-name

      Storage__QueueName              = azurerm_storage_queue.stq-bot-requests-presettie.name
      Storage__NotificationsQueueName = azurerm_storage_queue.stq-bot-notifications-presettie.name

      OAuth__ReturnUri                        = var.oauth-bot-return-uri
      OAuth__Keycloak__ClientId               = var.oauth-keycloak-client-id
      OAuth__Keycloak__RedirectUri            = var.oauth-keycloak-redirect-uri
      OAuth__Keycloak__OpenIdConfigurationUri = var.oauth-keycloak-openid-configuration-uri

      API__Url = "https://${azurerm_function_app_flex_consumption.func-presettie-api.default_hostname}/"

      "Logging__LogLevel__Microsoft.Hosting" = "Warning"
    },
    {
      for idx, scope in var.oauth-keycloak-scope : "OAuth__Keycloak__Scope__${idx}" => scope
    }
  )

  depends_on = [azurerm_function_app_flex_consumption.func-presettie-api]

  tags = local.tags
}

resource "azurerm_function_app_flex_consumption" "func-presettie-generator" {
  resource_group_name = azurerm_resource_group.rg-presettie.name
  location            = azurerm_resource_group.rg-presettie.location

  service_plan_id = azurerm_service_plan.asp-generator-presettie.id

  name = "func-presettie-generator-${var.env}"

  runtime_name    = "dotnet-isolated"
  runtime_version = "10.0"

  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.st-presettie.primary_access_key
  storage_container_endpoint  = "${azurerm_storage_account.st-presettie.primary_blob_endpoint}${azurerm_storage_container.stc-generator-deployments-presettie.name}"
  storage_container_type      = "blobContainer"

  instance_memory_in_mb  = 512
  maximum_instance_count = 10

  identity {
    type = "SystemAssigned"
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.appi-presettie.connection_string
  }

  app_settings = merge(
    {
      KeyVaultName = azurerm_key_vault.kv-presettie.name

      ReccoBeats__Url = "https://api.reccobeats.com/v1/"

      Musicae__Host = "spotify-extended-audio-features-api.p.rapidapi.com"

      Database__Name = var.database-name

      Storage__QueueName              = azurerm_storage_queue.stq-bot-requests-presettie.name
      Storage__NotificationsQueueName = azurerm_storage_queue.stq-bot-notifications-presettie.name

      OAuth__Spotify__ClientId              = var.oauth-spotify-client-id
      OAuth__Spotify__RedirectUri           = var.oauth-spotify-redirect-uri
      OAuth__Spotify__AuthorizationEndpoint = var.oauth-spotify-authorization-endpoint
      OAuth__Spotify__TokenEndpoint         = var.oauth-spotify-token-endpoint

      "Logging__LogLevel__Microsoft.Hosting" = "Warning"
    },
    {
      for idx, scope in var.oauth-keycloak-scope : "OAuth__Spotify__Scope__${idx}" => scope
    }
  )

  tags = local.tags
}

resource "azurerm_storage_account_static_website" "st-sw-presettie" {
  storage_account_id = azurerm_storage_account.st-presettie.id

  error_404_document = "index.html"
  index_document     = "index.html"
}
