_:
let
  stereo = [
    "FL"
    "FR"
  ];
  loopback = args: {
    name = "libpipewire-module-loopback";
    inherit args;
  };
in
{
  # Tracks played into the "Soundboard" sink are mixed with the mic into the
  # "Soundboard Mic" source, which is what Discord should use as its input.
  flake.nixosModules.soundboard = { pkgs, ... }: {
    services.pipewire.extraConfig.pipewire."90-soundboard" = {
      "context.objects" = [
        {
          factory = "adapter";
          args = {
            "factory.name" = "support.null-audio-sink";
            "node.name" = "soundboard";
            "node.description" = "Soundboard";
            "media.class" = "Audio/Sink";
            "audio.position" = stereo;
          };
        }
      ];

      "context.modules" = [
        # The virtual mic. Streams only link to sinks, so the mic and the
        # tracks are both sent to this loopback's sink side, and its source
        # side is what apps record from.
        (loopback {
          "node.description" = "Soundboard Mic";
          "capture.props" = {
            "node.name" = "soundboard_mix";
            "node.description" = "Soundboard Mic (mix input)";
            "media.class" = "Audio/Sink";
            "audio.position" = stereo;
          };
          "playback.props" = {
            "node.name" = "soundboard_mic";
            "node.description" = "Soundboard Mic";
            "media.class" = "Audio/Source";
            "audio.position" = stereo;
          };
        })
        # Default mic into the mix, through DeepFilterNet so only the voice is
        # cleaned. Making "Soundboard Mic" the system default source would
        # loop it into itself.
        {
          name = "libpipewire-module-filter-chain";
          args = {
            "node.description" = "Mic to Soundboard Mic";
            "filter.graph".nodes = [
              {
                type = "ladspa";
                name = "deepfilter";
                plugin = "${pkgs.deepfilternet}/lib/ladspa/libdeep_filter_ladspa.so";
                label = "deep_filter_mono";
                control."Attenuation Limit (dB)" = 90;
              }
            ];
            "audio.position" = [ "MONO" ];
            "capture.props"."node.name" = "soundboard_micfeed_capture";
            "playback.props" = {
              "node.name" = "soundboard_micfeed_playback";
              "target.object" = "soundboard_mix";
              "node.dont-reconnect" = true;
            };
          };
        }
        (loopback {
          "node.description" = "Soundboard to Soundboard Mic";
          "capture.props" = {
            "node.name" = "soundboard_to_mic_capture";
            "target.object" = "soundboard";
            "stream.capture.sink" = true;
            "node.dont-reconnect" = true;
          };
          "playback.props" = {
            "node.name" = "soundboard_to_mic_playback";
            "target.object" = "soundboard_mix";
            "node.dont-reconnect" = true;
          };
        })
        # Lets you hear the tracks on the default output.
        (loopback {
          "node.description" = "Soundboard to Speakers";
          "capture.props" = {
            "node.name" = "soundboard_to_speakers_capture";
            "target.object" = "soundboard";
            "stream.capture.sink" = true;
            "node.dont-reconnect" = true;
          };
          "playback.props"."node.name" = "soundboard_to_speakers_playback";
        })
      ];
    };
  };
}
