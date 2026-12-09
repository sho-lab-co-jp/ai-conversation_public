import SwiftUI

/// アプリで使っているオープンソースの著作権表記とライセンス原文。
struct LicensesView: View {
    var body: some View {
        List {
            Section {
                Text("声を作る部分は、以下のオープンソースソフトウェアとモデルで動いています。各原作者・配布元による本アプリの承認や推奨を示すものではありません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("このアプリのソースコード") {
                Text("このアプリは AGPL-3.0 のライブラリを使っているため、アプリ自体のソースコードも AGPL-3.0 で公開しています。")
                    .font(.footnote)
                Link("ai-conversation_public（GitHub）", destination: URL(string: "https://github.com/sho-lab-co-jp/ai-conversation_public")!)
            }

            Section("SBV2 Core ML / Style-Bert-VITS2") {
                Text("Style-Bert-VITS2（litagin 氏と貢献者）を Core ML で動かすライブラリ（sbv2-coreml 0.2.0）。ライセンスは AGPL-3.0（一部のユーザー辞書コードは LGPL-3.0）です。")
                    .font(.footnote)
                Link("sbv2-coreml（GitHub）", destination: URL(string: "https://github.com/Corvelis/sbv2-coreml")!)
                Link("Style-Bert-VITS2（GitHub）", destination: URL(string: "https://github.com/litagin02/Style-Bert-VITS2")!)
                Link("AGPL-3.0 原文", destination: URL(string: "https://www.gnu.org/licenses/agpl-3.0.html")!)
                Link("LGPL-3.0 原文", destination: URL(string: "https://www.gnu.org/licenses/lgpl-3.0.html")!)
                Link("第三者表記（THIRD_PARTY_NOTICES.md）", destination: URL(string: "https://github.com/Corvelis/sbv2-coreml/blob/main/THIRD_PARTY_NOTICES.md")!)
            }

            Section("声モデル JVNV F1（JP-Extra）") {
                Text("litagin 氏が JVNV コーパスで学習した原モデルの、AILogDev による Core ML 変換版を使っています。ライセンスは CC BY-SA 4.0 です。")
                    .font(.footnote)
                Link("原モデル（litagin/style_bert_vits2_jvnv）", destination: URL(string: "https://huggingface.co/litagin/style_bert_vits2_jvnv")!)
                Link("Core ML 変換版（AILogDev/sbv2-coreml-jvnv-f1-jp）", destination: URL(string: "https://huggingface.co/AILogDev/sbv2-coreml-jvnv-f1-jp")!)
                Link("CC BY-SA 4.0 原文", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
            }

            Section("日本語 DeBERTa") {
                Text("京都大学 自然言語処理研究グループの原モデルの、AILogDev による Core ML 変換版（FP32 / INT8）を使っています。ライセンスは CC BY-SA 4.0 です。")
                    .font(.footnote)
                Link("原モデル（ku-nlp/deberta-v2-large-japanese-char-wwm）", destination: URL(string: "https://huggingface.co/ku-nlp/deberta-v2-large-japanese-char-wwm")!)
                Link("Core ML 変換版（AILogDev/sbv2-coreml-common）", destination: URL(string: "https://huggingface.co/AILogDev/sbv2-coreml-common")!)
                Link("CC BY-SA 4.0 原文", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
            }

            Section("StackChan Talk / Local AI ネイティブ実装") {
                Text("sbv2-coreml に含まれるネイティブ実装の一部は Apache License 2.0 に基づきます。")
                    .font(.footnote)
                Link("Apache License 2.0 原文", destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
            }

            Section("Open JTalk（修正 BSD）") {
                licenseText(Self.openJTalkLicense)
            }

            Section("MeCab（修正 BSD）") {
                licenseText(Self.mecabLicense)
            }

            Section("Open JTalk 辞書 1.11（NAIST / UniDic・修正 BSD）") {
                licenseText(Self.dictionaryLicense)
            }
        }
        .navigationTitle("オープンソースライセンス")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func licenseText(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }

    private static let openJTalkLicense = """
    The Japanese TTS System "Open JTalk"
    developed by HTS Working Group
    http://open-jtalk.sourceforge.net/

    Copyright (c) 2008-2016 Nagoya Institute of Technology
                            Department of Computer Science
    All rights reserved.

    Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

    - Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
    - Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
    - Neither the name of the HTS working group nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
    """

    private static let mecabLicense = """
    Copyright (c) 2001-2008, Taku Kudo
    Copyright (c) 2004-2008, Nippon Telegraph and Telephone Corporation
    All rights reserved.

    Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

    - Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
    - Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
    - Neither the name of the Nippon Telegraph and Telephone Corporation nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
    """

    private static let dictionaryLicense = """
    Copyright (c) 2009, Nara Institute of Science and Technology, Japan.
    All rights reserved.

    Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

    - Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
    - Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
    - Neither the name of the Nara Institute of Science and Technology (NAIST) nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

    ---

    Copyright (c) 2011-2017, The UniDic Consortium
    All rights reserved.

    Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

    - Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
    - Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
    - Neither the name of the UniDic Consortium nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
    """
}
