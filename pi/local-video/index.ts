/**
 * Lets the user make videos by talking: one tool that makes or changes a clip.
 *
 * Loaded by Home Manager at ~/.pi/agent/extensions/local-video/index.ts, on
 * hosts with the CUDA build only. The local-video command unloads pi's local
 * model for the run; pi's next request loads it again.
 */

// @ts-nocheck
import { formatClip, formatProgress, makeClip } from "./core.ts";

const text = (description) => ({ type: "string", description });

export default function localVideoExtension(pi) {
  pi.registerTool({
    name: "make_video",
    label: "Video",
    description:
      "Make a 5-second video clip with sound on this machine, or a changed version of an earlier clip. A draft (704x384) takes about 2 minutes, a full clip (1280x704) about 7.",
    promptSnippet: "Make or change a 5-second video clip with sound",
    promptGuidelines: [
      "To change a clip, call make_video with from and only the fields that change; the other fields and the seed stay the same. A changed scene is given whole, with the people and things that stay described as before.",
      "When the user approves a draft, make the full clip with only from and quality full: it then starts from the same picture.",
    ],
    parameters: {
      type: "object",
      properties: {
        from: text("Id of the clip to change. Omit for a new clip."),
        scene: text(
          "One continuous shot in plain, factual English, 2 to 4 sentences: camera, who (age, hair, clothes), where (with the country), what happens. Give light, weather and surfaces only as the user described them, without embellishment. Name a drawn or animated style first. Leave spoken words out.",
        ),
        speech: {
          type: "array",
          description: "Spoken lines in order, short enough for 5 seconds in total. [] for none.",
          items: {
            type: "object",
            properties: {
              speaker: text('Who and how, in English: "The old man with a calm, low voice"'),
              text: text(
                "The user's exact words, kanji included. Only a word that the user says was misread is written in kana.",
              ),
            },
            required: ["speaker", "text"],
          },
        },
        look: {
          type: "string",
          enum: ["natural", "cinematic", "none"],
          description:
            "natural (default): ordinary camera footage. cinematic: only when the user asks for a film-like look. none: animation, drawings and other styles.",
        },
        sound: text("Sounds of the scene, in English"),
        music: text('Background music, in English, or "none" (default)'),
        quality: { type: "string", enum: ["draft", "full"], description: "Default: draft for a new clip, else that of from" },
        seed: { type: "integer", minimum: 0, description: "Only to get another take of the same clip: any new number" },
      },
    },
    executionMode: "sequential",

    async execute(_toolCallId, params, signal, onUpdate) {
      const request = params.from ? params : { quality: "draft", ...params };
      const clip = await makeClip(request, {
        signal,
        onProgress: (progress) =>
          onUpdate?.({ content: [{ type: "text", text: formatProgress(progress) }], details: undefined }),
      });
      return { content: [{ type: "text", text: formatClip(clip) }], details: clip };
    },
  });
}
