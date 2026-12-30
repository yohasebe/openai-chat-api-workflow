# OpenAI Chat API Workflow for Alfred

<img src='./icons/openai.png' style='height:120px;' alt=''/>

🎩 An [Alfred](https://www.alfredapp.com/) workflow for using OpenAI's models. Ask a question in Alfred, or send text selected in another app, and continue the conversation in your browser. It also works with files, images and speech.

Download [**OpenAI Chat API Workflow**](https://github.com/yohasebe/openai-chat-api-workflow/raw/main/openai-chat-api.alfredworkflow) (version `6.6.0`) · [Change log](./CHANGELOG.md)

<img src="./docs/img/OpenAI-Alfred-Workflow.png" width="600" alt="Alfred showing the workflow's actions" />

[Getting Started](#getting-started) · [Asking Questions](#asking-questions) · [The Web UI](#the-web-ui) · [Files and Screen Captures](#files-and-screen-captures) · [Images](#images) · [Voice](#voice) · [Settings](#settings) · [Privacy and Data](#privacy-and-data) · [Troubleshooting](#troubleshooting)

## Getting Started

You need Alfred 5 or 6 with the [Powerpack](https://www.alfredapp.com/shop/), and an [OpenAI API key](https://platform.openai.com/account/api-keys).

1. Open the downloaded file and import it into Alfred.
2. Enter your API key in the workflow's settings, or [keep it in 1Password or the keychain](#api-key).
3. Allow Alfred in `System Settings` → `Privacy & Security` → `Accessibility`.
4. Open Alfred, type `gpt what is a large language model?` and press Return. The answer opens in your browser, and you can reply to it there.

<img src="./docs/img/flow-direct-query.svg" width="700" alt="Typing gpt and a question in Alfred opens the answer in the web UI">

To use hotkeys, open the workflow in Alfred Preferences and double-click a light purple block to assign keys. The note on each block says what it does. Give Text-to-Speech and Stop Text-to-Speech different keys.

## Asking Questions

For a direct answer, type `gpt` and your question. To choose from four modes, start in one of these ways:

- Type `openai` and the text
- Type the text and choose `OpenAI Query` from Alfred's fallback searches
- Select text in any app, press the universal action hotkey and choose `OpenAI Query`

Then pick a mode:

- **Direct Query** sends the text as it is
- **Prepend Text + Query** and **Append Text + Query** add a line before or after it, such as "Translate into French:"
- **Generate Image** uses it as an image prompt

<img src="./docs/img/flow-selected-text.svg" width="700" alt="Selected text sent with OpenAI Query and Prepend Text + Query">

Each question from Alfred starts a new chat, and so does each image prompt when `Stream output` is on. To continue a chat, reply in the browser.

## The Web UI

The web UI runs on your Mac and opens in your browser. Type `openai-webui` or use the Open webui hotkey to start a new chat. **This clears the current chat**, so export it and save any images you want to keep first.

<img src="./docs/img/web-ui.svg" width="700" alt="The web UI start screen">

Choose `Chat` for a conversation or `Image` to make an image. In a chat, two switches above the message box can be changed before each message. Press the ⓘ beside an option to read what it does (in recent browsers).

- `Web search` lets the model search the web and link to its sources. It is on by default
- `Create images` lets it draw or edit images in its replies. It is off by default; if you ask for a picture, the reply should tell you to turn it on

Both cost extra (see [Settings](#settings)). Press `Send` or ⌘/Ctrl+Enter to send. `Cancel` stops waiting for a reply, but OpenAI may still finish it and charge for it.

<img src="./docs/img/web-ui-chat.svg" width="700" alt="The web UI showing a conversation">

If you ask for a diagram or a chart in SVG, the reply shows it as a picture, with its source folded below. Click the picture to enlarge it.

- `Edit message` puts your last question back in the message box, and removes it and its answer from the chat.
- `New chat` discards the conversation and starts over.
- `Export chat` saves the messages and settings as a JSON file. Attached files and generated images are not included, so save those separately. A chat you imported may still contain files, so check it before you share it.
- `Import chat` opens an exported chat in place of the current one. Import only files you trust.

**Choosing a model**

Set the model and its reasoning effort in the workflow settings, or on the start screen for one chat. The default model is an inexpensive one. Higher reasoning effort suits harder questions, but replies take longer. The values you can choose depend on the model.

**Browser**

The web UI opens in your default browser, or in Safari if the default cannot be identified. Safari, Chrome, Edge and Brave reuse a tab that already shows it.

## Files and Screen Captures

Attach a file with `Attach file` in the web UI, or select it in Finder and use the `OpenAI File Input` universal action. You can ask about:

- Images (PNG, JPEG, GIF, WebP)
- PDF, Word, ODT and RTF documents
- Excel, CSV and TSV spreadsheets
- PowerPoint presentations
- Plain text, Markdown and source code

You can ask more about a file without attaching it again. As long as the message it came with is within the `Memory span`, the workflow sends the file again with each question, and you pay for those input tokens each time. One request can carry up to 50 MB of files, including images made in the chat. Newer files go first, and any that do not fit are left out.

To ask about something on your screen, type `openai-vision` and drag over the area.

<img src="./docs/img/flow-vision.svg" width="700" alt="Screen capture with openai-vision">

## Images

**Making an image**

Choose `Image` on the start screen, describe the image and press `Generate image`. You can also use the Generate Image mode from Alfred.

<img src="./docs/img/web-ui-image.svg" width="700" alt="The web UI in image mode">

Higher quality costs more and can take over a minute. OpenAI may ask you to [verify your organization](https://help.openai.com/en/articles/10910291-api-organization-verification) before you can use its image models.

The image opens in a chat. If you start from Alfred, `Stream output` must be on in the settings for this.

**Asking about it or changing it**

Write in the message box below the image, then press one of two buttons:

- `Send` asks the model about the image. With `Create images` on, the model can also change the image or draw a new one
- `Edit image` changes the latest image in the chat, using your words as they are

<img src="./docs/img/web-ui-image-result.svg" width="700" alt="A generated image in a chat, with the Edit image and Send buttons">

The second picture below was made from the first with this request: "Make it evening with warm lamp light, and add an orange cat sleeping curled up on the armchair. Keep everything else the same."

<img src="./docs/img/example-generate.jpg" width="345" alt="A watercolor of a reading nook by a rainy window"> <img src="./docs/img/example-refine.jpg" width="345" alt="The same reading nook in the evening with a cat on the armchair">

**During a conversation**

With `Create images` on, ask for an image in a message, then ask for changes in the next one. The model takes the conversation into account.

<img src="./docs/img/web-ui-chat-image.svg" width="700" alt="A chat with Create images on: a picture, and a message asking for a change">

**Editing your own image**

Attach an image, describe the change and press `Edit image`. The attached image is used instead of the latest one in the chat.

<img src="./docs/img/web-ui-image-edit.svg" width="700" alt="An image attached in a chat, with the Edit image and Send buttons">

You can also start from Finder with the `OpenAI Image Edit` universal action, or type `openai-capture-edit` to edit part of the screen.

## Voice

**Speaking a prompt**

Press `Voice input` in the web UI and speak. Recording stops after five seconds of silence, or when you press `Stop recording`. The text appears in the message box, where you can check it before sending. To keep the audio, press `Save recording` within 10 seconds. If you also want to attach a file, record first: voice input removes an attached file.

You can also record in Terminal with the keyword `openai-speech`. This needs [SoX](https://formulae.brew.sh/formula/sox).

**Transcribing an audio file**

Select an audio file (mp3, mp4, m4a, wav, flac, webm or ogg, up to 25 MB) in Finder and use the `OpenAI Speech-to-Text` universal action. The transcript is copied to the clipboard.

Turn on `Audio to English` in the settings to get an English translation instead of the original transcript. This takes an extra request, and works for transcripts of up to 16,000 bytes, or about 5,000 Japanese characters.

**Having text read aloud**

- In the web UI, press `Read reply aloud`, or turn on `Automatic reading` to hear every reply. While it reads, the same button stops it
- Select text in any app and use the `OpenAI Text-to-Speech` universal action
- Type `openai-tts` and the text

Choose a voice with `openai-set-voice`. The workflow checks the speech against the text. A part that differs too much is made once more, and the speech is not played if it still does not match. The audio is kept for a while, so reading the same text again with the same voice, model and instructions needs no new request. If you stop before the audio is ready, it may still be made and charged for.

## Settings

Open the settings with the keyword `openai-config` or `Workflow settings` in the web UI. Settings marked * can also be changed on the start screen for one chat or image.

<a id="api-key"></a>
**API key**

`OpenAI API key` takes the key itself or a reference to it. Alfred stores this setting in the workflow's folder, which is synced if you sync your Alfred preferences. With a reference, the key stays out of that folder. To replace a key entered directly, type `openai-set-key` and the new key. If you use a reference, change the key in 1Password or the keychain instead.

*1Password*: enter `op://Vault/Item/field`. This needs the [1Password CLI](https://developer.1password.com/docs/cli/) on each Mac, and "Integrate with 1Password CLI" turned on in the app's Developer settings. Reading the key makes each request a little slower.

```
brew install --cask 1password-cli
```

*Keychain*: enter `keychain:openai-api`, and add the key under that name on each Mac. The command asks for the key.

```
security add-generic-password -s openai-api -a openai -w
```

**Chat**

- **Model** * and **Reasoning effort** *: see [The Web UI](#the-web-ui)
- **Memory span** *: how many recent messages are sent with each question, counting the new one (default: `20`). More messages cost more. The start screen's value applies to the first question only
- **System content** *: instructions for the model, called `System prompt` on the start screen
- **Add emoji to response** *: called `Emoji in replies` on the start screen (default: on)
- **Web search** *: on by default. This setting applies to new chats; in a chat that is open, use the switch above the message box. It adds input tokens to every message, even when no search is made, and each search has a fee
- **Create images in chat** *: off by default. Each image is billed. For questions from Alfred, `Stream output` must be on
- **Max characters**: the longest prompt accepted (default: `100000`)
- **Timeout (sec)**: how long to wait for an answer when `Stream output` is off (default: `240`)

**Images**

- **Image generation model** *, and the **size**, **quality**, **moderation** and **background** * of new images

**Voice**

- **Text-to-speech model**, **voice** and **speed** (0.25 to 4.0)
- **TTS instructions**: how the text is spoken, such as the tone
- **Automatic text to speech**: read every answer aloud (default: off)
- **Transcription Model**
- **Audio to English**: translate transcripts into English (default: off)
- **Processes after recording**: what the Terminal recorder does when it stops

**Web UI and other**

- **Stream output**: show answers from Alfred in the browser as they are written. When off, they appear in Alfred's Large Type (default: on). Chats in the browser always stream
- **Web UI mode**: `Light`, `Dark`, or `Auto` to follow macOS (default: `Auto`)
- **Web UI text size**: `M`, `L` or `XL` (default: `M`)
- **Hide speech buttons**: hide the voice and reading buttons (default: off)
- **Check for new versions**: the start screen looks up the latest version number on GitHub, at most once a day, and shows a download link when there is a newer one. Nothing is installed for you (default: on)
- **Save folder**: an existing folder where answers are saved as Markdown files and generated images are copied. It cannot be inside the workflow's folder or its cache
- **Sound**: play a sound when an answer or an error arrives (default: off)
- **Debug mode**: add details to error messages (default: off)
- **Web UI port** and **Streaming port**: change these if another program uses them (default: `8787` and `8788`)
- **Loopback address**: `127.0.0.1` or `localhost` (default: `127.0.0.1`)
- **Base URL**: for a different API endpoint. Text-to-speech always uses OpenAI

## Privacy and Data

- The web UI can be reached only from your Mac. Requests go straight from your Mac to OpenAI, or to the Base URL you set. By default, OpenAI does not train its models on data sent through the API.
- With `Check for new versions` on, the workflow reads a version number from GitHub. GitHub sees your IP address, but no prompts, chats, files or API keys are sent.
- Files you ask about are uploaded to OpenAI, and the workflow asks for them to be deleted after each reply. If a deletion fails, the file may stay in your OpenAI storage.
- Questions, answers, image prompts and transcripts are copied to the clipboard, so a clipboard history may keep them too.
- Files, audio, images and pages are cached on your Mac. Starting a new chat clears the history, but the files may remain. When the server starts, it removes most files that are more than seven days old. Files used in the current chat are kept, and so is speech you have played within those seven days.
- To see what you have used, type `openai-usage`.

## Troubleshooting

- **A port is in use**: choose another port above 1023 for `Web UI port` or `Streaming port`.
- **The web UI does not load**: type `openai-restart-server`. This also clears the current chat. If it does not help, switch the `Loopback address`.
- **No error notifications appear**: allow notifications for Alfred in `System Settings` → `Notifications`.
- **The server stops after a while**: it stops two hours after the last question or page load, even if a tab is open. To change this, set `http_keep_alive` (in seconds) among the workflow's environment variables, under `[x]` in Alfred.
- **Finding the log**: see `workflow.log` in the workflow's cache folder.

## Author

Yoichiro Hasebe (<yohasebe@gmail.com>)

## License

The MIT License

## Disclaimer

The author assumes no responsibility for any potential damages arising from the use of this software.
