# OpenAI Chat API Workflow for Alfred

<img src='./icons/openai.png' style='height:120px;'/>

🎩 An [Alfred 5](https://www.alfredapp.com/) workflow that brings OpenAI's models to your Mac: ask questions from Alfred or from any app, continue the conversation in a web UI that runs on your Mac, and work with files, images and your voice.

📦 Download [**OpenAI Chat API Workflow**](https://github.com/yohasebe/openai-chat-api-workflow/raw/main/openai-chat-api.alfredworkflow) (version `6.2.0`)

📝 See the [Change Log](./CHANGELOG.md) for what changed in each version.

<img src="./docs/img/OpenAI-Alfred-Workflow.png" width="600" />

## What You Can Do

- **Ask from anywhere**: type a question in Alfred, or send text selected in any app. See [Asking Questions](#asking-questions).
- **Keep the whole conversation in view**: answers stream into a web UI on your Mac, where you can continue the chat, edit your last message, and export or import the conversation. See [The Web UI](#the-web-ui).
- **Ask about files and your screen**: attach a PDF, an Office document, an image or code, or select part of the screen and ask about it. See [Files and Screen Captures](#files-and-screen-captures).
- **Create and refine images**: generate an image, then keep describing changes until it looks right, or edit an image of your own. See [Images](#images).
- **Use your voice**: speak a prompt, and have answers read aloud. See [Voice](#voice).
- **Keep your key and data under control**: requests go from your Mac to OpenAI, the API key can stay in 1Password or the keychain, and no extra software is needed. See [Privacy and Data](#privacy-and-data).

<img src="./docs/img/web-ui-chat.svg" width="700" alt="The web UI showing a conversation">

## Getting Started

**Requirements**

- Alfred 5 with the [Powerpack](https://www.alfredapp.com/shop/)
- An [OpenAI API key](https://platform.openai.com/account/api-keys)

No other software is needed, except the optional 1Password CLI (see [API Key](#api-key)) and SoX for the Terminal recorder (see [Voice](#voice)).

**Installation**

1. Download and open [**OpenAI Chat API Workflow**](https://github.com/yohasebe/openai-chat-api-workflow/raw/main/openai-chat-api.alfredworkflow)
2. Enter your OpenAI API key in the workflow's settings (see [API Key](#api-key) to keep it in 1Password or the keychain instead)
3. Allow Alfred in `System Settings` → `Privacy & Security` → `Accessibility`

To replace a saved key later, type the keyword `openai-set-key` followed by the new key.

**Hotkeys**

Hotkeys are set in the workflow editor in Alfred Preferences: double-click a light purple hotkey element to assign keys.

1. Open webui (recommended)
2. OpenAI Direct Query
3. Selected text to OpenAI
4. Screen capture for image editing
5. Screen capture for image understanding
6. Speech-to-Text (the Terminal recorder; see [Voice](#voice))
7. Text-to-Speech (Selected Text)
8. Stop Text-to-Speech (Selected Text): give it keys different from Text-to-Speech

## Asking Questions

**From Alfred**

- Type `gpt`, a space, and your question (e.g., "**gpt** what is a large language model?"), or use the OpenAI Direct Query hotkey
- Type `openai`, a space, and your text, then choose a mode
- Type your text and choose `OpenAI Query` from Alfred's fallback searches

The answer opens in the web UI (in Alfred's Large Type if the Stream output setting is off). A question asked this way starts a new conversation; to continue one, reply on the chat screen.

<img src="./docs/img/flow-direct-query.svg" width="700" alt="Typing gpt and a question in Alfred opens the answer in the web UI">

**From selected text**

Select text in any app, then press the universal action hotkey and choose `OpenAI Query`, or use the Selected text to OpenAI hotkey. Pick a mode:

- **Direct Query**: send the text as it is
- **Prepend Text + Query** / **Append Text + Query**: add a line before or after the text, such as "Translate into French:"
- **Generate Image**: use the text as an image prompt

<img src="./docs/img/flow-selected-text.svg" width="700" alt="Selected text sent with OpenAI Query and Prepend Text + Query">

## The Web UI

Open the web UI with the keyword `openai-webui` or the Open webui hotkey. It runs on a small server inside the workflow and opens in your browser.

<img src="./docs/img/web-ui.svg" width="700" alt="The web UI start screen">

- `Chat` and `Image`, above the message box on the start screen, switch between its two modes
- In `Chat`, turn on `Web search` to let the model search the web and link to its sources, or `Create images` to let it draw or edit images in a reply. You can change either switch above the message box before each message. Both are off by default (see [Settings](#settings) for costs)
- `Send` (or ⌘/Ctrl+Enter in the message box) sends the message; in `Image` mode the same button reads `Generate image`, or `Edit image` with an attached image, and the shortcut does the same. `Cancel` stops waiting for a response, though OpenAI may still complete and bill the request
- `Clear` empties the message box; `New chat`, at the top of the chat screen, discards the conversation; `Edit message` on your last message lets you rewrite it and send it again
- `Attach file` adds a file to the next message; `Voice input` records a message; `Read draft aloud` on the start screen and `Read reply aloud` on the chat screen read text aloud, and `Stop reading` stops it
- `Choose voice` and `Automatic reading` change text-to-speech settings; `Workflow settings` opens the workflow settings
- `Export chat` and `Import chat` on the chat screen, and `Import chat` on the start screen, save a conversation to a JSON file and load it again. The file holds the messages and the conversation's settings, such as the model; files attached in the web UI and generated images are not included, but content inside a chat you imported is kept as it was. Importing replaces the current chat
- `Clear cache`, below the settings on the start screen and at the top right of the chat screen, removes cached files (see [Privacy and Data](#privacy-and-data))

<a id="choosing-a-model"></a>
**Choosing a model**

The model and its reasoning effort are chosen in the workflow settings, and can be changed for a conversation on the start screen.

- The default model is an inexpensive one that handles everyday questions well. Switch to a more capable model for harder tasks.
- Reasoning effort sets how long the model thinks before answering. `none` answers fastest; higher values, up to `xhigh` or `max` where the model accepts them, think longer and take longer. The web UI offers only the values the selected model accepts, and the workflow falls back to the model's default if a saved combination is not accepted.
- Flagship `pro` models and the `o`-series are not included: this workflow is made for quick turnaround.
- When OpenAI retires a model, it is removed from the workflow, and a saved setting naming it falls back to the default.

**Light and dark**

The `Web UI mode` setting chooses `light`, `dark`, or `auto`, which follows macOS.

<img src="./docs/img/web-ui-themes.svg" width="700" alt="The web UI in light and dark mode">

**Browser**

The web UI opens in your default browser. In the following browsers and in Safari, a tab that already shows the web UI is reused; any other browser opens a new tab each time.

- Google Chrome (Stable, Beta, Dev, etc.)
- Microsoft Edge (Stable, Beta, Dev, etc.)
- Brave Browser

Safari is used if the default browser cannot be detected. If the web UI does not work as expected after you change the default browser, restart its server with the keyword `openai-restart-server`.

## Files and Screen Captures

Attach a file with `Attach file` in the web UI and ask about it.

You can ask follow-up questions without attaching the file again while the message it came with is within the `Memory span`. The workflow sends the file again with each of those questions, so its contents count toward input token costs each time. One request can carry up to 50 MB of files in all, including images made in the chat: the newest go first, and one that no longer fits is left out.

<img src="./docs/img/web-ui-file.svg" width="700" alt="A PDF attached in the web UI with a question about it">

- **Images**: PNG, JPG, JPEG, GIF, WebP
- **Documents**: PDF, Word (.doc, .docx), ODT, RTF
- **Spreadsheets**: Excel (.xls, .xlsx), CSV, TSV
- **Presentations**: PowerPoint (.ppt, .pptx)
- **Text and code**: .txt, .md, .json, .html, .xml, .py, .rb, .js, .ts, .java, .c, .cpp, .go, .rs, .swift, .sql, and many more

Files can be up to 50 MB. In Finder, you can also send a file with the `OpenAI File Input` universal action.

To ask about something on your screen, type `openai-vision` (or use the Screen capture for image understanding hotkey) and drag over the area. You can then type a question in Alfred, or leave it empty, and the answer opens in the web UI (in Large Type if Stream output is off).

<img src="./docs/img/flow-vision.svg" width="700" alt="Screen capture with openai-vision">

## Images

**Generating**

Choose `Image` on the start screen, describe the image and press `Generate image`, or use the Generate Image mode from Alfred or selected text. The image settings (model, size, quality, content moderation and background) are below the message box.

<img src="./docs/img/web-ui-image.svg" width="700" alt="The web UI in image mode">

An example made with the prompt "A cozy reading nook beside a rainy window: an armchair with a knitted blanket, a stack of books and a mug of tea on a small wooden table. Soft watercolor illustration.":

<img src="./docs/img/example-generate.jpg" width="700" alt="A watercolor of a reading nook by a rainy window">

The image models differ in speed and in how precisely they follow edits; the default is a fast one for everyday images. The `xhigh` and `max` qualities use more output tokens and can take over a minute. To use the GPT Image models, you may need to complete the [API Organization Verification](https://help.openai.com/en/articles/10910291-api-organization-verification) in your [developer console](https://platform.openai.com/settings/organization/general).

**Refining**

Below a generated image, describe what to change under `Changes` and press `Refine image` (or ⌘/Ctrl+Enter). The latest image is used as the starting point each time, and every step stays on the page.

<img src="./docs/img/web-ui-image-result.svg" width="700" alt="A generated image with the Changes box and the Refine image button">

The example above, refined with "Make it evening with warm lamp light, and add an orange cat sleeping curled up on the armchair. Keep everything else the same.":

<img src="./docs/img/example-refine.jpg" width="700" alt="The same reading nook in the evening with a cat on the armchair">

**Editing your own image**

Attach an image with `Attach file` on the start screen and describe the change. In `Chat` mode, press `Edit image` (`Send` asks about the image instead, or can also edit it when `Create images` is on); in `Image` mode, the main button becomes `Edit image`. You can also start from Finder with the `OpenAI Image Edit` universal action, or from a screen capture with the keyword `openai-capture-edit` or the Screen capture for image editing hotkey.

<img src="./docs/img/web-ui-image-edit.svg" width="700" alt="An attached image with the Edit image button">

## Voice

**Speaking a prompt**

Press `Voice input` in the web UI and speak. Recording stops after five seconds of silence, or when you press `Stop recording`. The recording is transcribed into the message box, where you can check it before sending. A `Save recording` button appears for about 10 seconds if you want to keep the audio. Voice input clears an attached file, so attach files after recording.

<img src="./docs/img/web-ui-voice.svg" width="700" alt="The web UI while recording voice input">

There is also a recorder that runs in Terminal, started with the keyword `openai-speech` or the Speech-to-Text hotkey. It needs SoX (`rec`).

**Transcribing an audio file**

Select an `mp3`, `mp4`, `m4a`, `wav`, `flac`, `webm` or `ogg` file (up to 25 MB) in Finder and choose the `OpenAI Speech-to-Text` universal action. The transcript is plain text.

With the `Audio to English` setting, transcripts of recordings and audio files are also translated into English, which adds a request to a text model. A transcript over 16,000 bytes (about 5,000 Japanese characters) is not translated. If translation fails, the audio is kept and the message says where the transcript was saved, if it could be.

**Having text read aloud**

- Press `Read reply aloud` on the chat screen (or `Read draft aloud` on the start screen), and `Stop reading` to stop; `Automatic reading` reads every new reply
- Select text in any app, press the universal action hotkey, and choose `OpenAI Text-to-Speech`
- Type `openai-tts`, a space, and the text

`openai-set-voice` chooses the voice. Each reading is a separate API request. Speech that departs from the text, such as a reply instead of a reading, is not played, and a message says why.

## Settings

Open the settings with `Workflow settings` in the web UI or the keyword `openai-config`. Settings marked (web UI) can also be changed on the web UI's start screen for the conversation you start there. Names below are as they appear in the settings.

<a id="api-key"></a>
**API Key**

- **OpenAI API key**: your key, or a reference to where it is kept. Alfred stores this setting in the workflow's folder, which is synced if you sync your Alfred preferences. A reference keeps the key itself out of that folder. The key is read again for every request, which takes about a second with 1Password and no noticeable time with the keychain:
  - `op://Vault/Item/field` reads the key from 1Password with the [1Password CLI](https://developer.1password.com/docs/cli/). The CLI is separate from the 1Password app: install it with `brew install --cask 1password-cli` on every Mac that runs the workflow, and turn on Settings › Developer › Integrate with 1Password CLI in the app. To check a reference without showing the key: `op read "op://Vault/Item/field" >/dev/null && echo OK`
  - `keychain:` followed by a name reads the key from a generic password in your keychain whose service is that name. For example, with `keychain:openai-api`, add it with `security add-generic-password -s openai-api -a openai -w` (you are prompted for the key) on each Mac that runs the workflow, and check it with `security find-generic-password -s openai-api -w >/dev/null && echo OK`

  A key read through a reference is used for the request and not stored. If it cannot be read, the result says why.
- **Base URL**: change it only if you use a different endpoint. Text-to-speech always goes to OpenAI. (default: `https://api.openai.com/v1`)

**Chat**

- **Model** and **Reasoning effort** (web UI): see [Choosing a model](#choosing-a-model)
- **Memory span** (web UI): how many recent messages are sent as context, counting the new one. More messages use more tokens. The start screen's value applies to the first request; replies on the chat screen use this setting. (default: `20`, range `2`–`100`)
- **System content**: instructions sent with every query; the start screen's `System prompt` sets them for one conversation
- **Add emoji to response** (web UI): asks the model to add fitting emoji (default: enabled)
- **Web search** (web UI): lets the model search the web. Turning it on adds about 4,400 input tokens to every message, even when the model does not search. Each search also carries a fee (default: disabled)
- **Create images in chat** (web UI): lets the model create or edit images using the workflow's image settings. You pay for each image it generates. Needs Stream output (default: disabled)
- **Max characters**: the longest prompt accepted (default: `100000`)
- **Timeout (sec)**: how long to wait for a reply when Stream output is off (default: `240`). Raise it for a high reasoning effort with streaming off. Streaming does not use it: a streamed reply may take up to 12 minutes.

**Images**

- **Image generation model**, **Image size for GPT Image**, **Image quality for GPT Image**, **Moderation for GPT Image**, **Background for GPT Image** (web UI): the defaults for new images

**Voice**

- **Text-to-speech model**, **Text-to-speech voice**, **Text-to-speech speed** (0.25 to 4.0) and **TTS instructions** (how the text is spoken, such as the tone)
- **Automatic text to speech**: read every answer aloud; `Automatic reading` in the web UI changes it (default: disabled)
- **Transcription Model**
- **Audio to English**: translate transcripts into English (default: disabled)
- **Processes after recording**: what the Terminal recorder does when it stops

**Web UI and other**

- **Stream output**: show answers as they are written. When off, answers are shown in Alfred's Large Type. (default: enabled)
- **Web UI mode**: `light`, `dark` or `auto` (default: `auto`)
- **Hide speech buttons**: hide the voice and text-to-speech buttons (default: disabled)
- **Save folder**: if set, text results are saved here as Markdown files and generated images are copied here. The folder must exist, and may not be inside the workflow folder or its cache. (default: not set)
- **Sound**: play a sound when a response or an error arrives (default: disabled)
- **Debug mode**: add details to error messages (default: disabled)
- **Web UI port** and **Streaming port**: change either if another program uses it (defaults: `8787`, `8788`)
- **Loopback address**: `127.0.0.1` or `localhost`; try the other if the web UI does not load (default: `127.0.0.1`)

## Privacy and Data

- The web UI's server listens on this Mac only. Requests go from the workflow to OpenAI (or to the Base URL you set); OpenAI does not use data sent through its API for training by default.
- With each message, the workflow uploads attachments within the memory span to OpenAI's Files API and asks OpenAI to delete them after the reply. If deletion fails, a file may remain in your OpenAI storage. The local copies stay in the cache while the conversation is current. An image sent with `Edit image` goes directly to the image edit request and is not stored in your Files storage.
- Uploaded files, audio, generated images and pages are cached in the workflow's cache folder. Files older than 7 days are removed when the server starts, and `Clear cache` removes them on demand. The current conversation and its files and images are kept. Images made in `Image` mode are kept only until you start a new image session, which `New chat` and reopening the web UI both do, so use the Save folder setting or download the ones you want.
- Type `openai-usage` to open OpenAI's [usage page](https://platform.openai.com/usage).

## Troubleshooting

- **A port is in use**: choose another free port above 1023 for Web UI port or Streaming port in the settings.
- **The web UI does not load**: restart its server with `openai-restart-server`, or switch the Loopback address setting.
- **No error notifications appear**: allow notifications for Alfred in `System Settings` → `Notifications`.
- **Logs**: `workflow.log` in the workflow's cache folder, rotated at about 1 MB (up to 5 files).
- **The server stops after a while**: it stops 2 hours after a web UI page was last opened or reloaded; working in a page that is already open does not count. Change this with the `http_keep_alive` environment variable (seconds), found under `[x]` at the top right of the workflow settings.

## Author

Yoichiro Hasebe (<yohasebe@gmail.com>)

## License

The MIT License

## Disclaimer

The author assumes no responsibility for any potential damages arising from the use of this software.
