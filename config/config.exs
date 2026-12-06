# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

import Config

config :ash, :validate_domain_resource_inclusion?, false
config :ash, :validate_domain_config_inclusion?, false
config :ash, :missed_notifications, :ignore
config :ash, default_string_length_count: :codepoints

# graphlaw_ex supervision knobs, projected onto :graphlaw_ex by AshR2RML.Application.
# Lease policy defaults to :required (fail closed); set :none_allowed only per-env.
config :ash_r2rml,
  graphlaw_lease_policy: :required,
  graphlaw_limits: [timeout_ms: 5_000, max_queue: 64]

import_config "#{Mix.env()}.exs"
