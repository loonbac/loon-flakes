-- Enruta el audio de ytm-rs al sumidero pear_twitch.
-- ytm-rs reproduce por ALSA (rodio/cpal) a través del plugin pipewire-alsa,
-- que lo expone como el stream `alsa_playback.ytm-rs`. Al fijar el
-- target.object en la metadata default durante node-added, el enlace de
-- WirePlumber conecta ese stream al sumidero y no al sink por defecto.

local log = Log.open_topic("s-custom-ytm-rs-twitch-sink")
log:info("ytm-rs twitch sink hook loaded")

local function enrutarAlSumidero(event)
  local node = event:get_subject()
  local source = event:get_source()
  local nodes_om = source:call("get-object-manager", "node")
  local metadata_om = source:call("get-object-manager", "metadata")

  local target = nodes_om:lookup {
    Constraint { "node.name", "=", "pear_twitch", type = "pw" },
  }
  local metadata = metadata_om:lookup {
    Constraint { "metadata.name", "=", "default" },
  }
  if not target or not metadata then
    log:info("pear_twitch sink or default metadata not available yet")
    return
  end

  local serial = target.properties["object.serial"]
  metadata:set(node["bound-id"], "target.object", "Spa:Id", serial)
  log:info(node, "ytm-rs routed to pear_twitch (serial " .. tostring(serial) .. ")")
end

SimpleEventHook {
  name = "custom/ytm-rs-twitch-sink",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "node-added" },
      Constraint { "media.class", "=", "Stream/Output/Audio" },
      Constraint { "node.name", "=", "alsa_playback.ytm-rs", type = "pw" },
    },
  },
  execute = enrutarAlSumidero,
}:register()
