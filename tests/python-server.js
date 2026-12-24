// code-mereology-leaf: lisp/sd-leaf-python-lsp.md
// 隔離測試專用。回覆初始化、索取工作區設定、回報診斷及模擬服務異常退出。
'use strict'
const fs = require('node:fs')
let pending = Buffer.alloc(0)

// 以 UTF-8 位元組長度產生 LSP 訊息。
function send(data) {
    const body = JSON.stringify({jsonrpc: '2.0', ...data})
    process.stdout.write('Content-Length: ' + Buffer.byteLength(body) + '\r\n\r\n' + body)
}

// 只記錄要核對的欄位，不寫出行程環境或原文。
function receive(message) {
    switch (message.method) {
        case 'traceforge/testExit':
            process.exit(1)
        case 'initialize':
            send({id: message.id, result: {capabilities: {textDocumentSync: 1}}})
            break
        case 'initialized':
            send({id: 800, method: 'workspace/configuration',
                  params: {items: [{section: 'python'}, {section: 'basedpyright'}, {section: 'unknown'}]}})
            break
        case 'textDocument/didOpen': {
            const {uri, languageId} = message.params.textDocument
            if (languageId !== 'python') throw new Error('文件語言不符')
            const range = {start: {line: 0, character: 0}, end: {line: 0, character: 4}}
            send({method: 'textDocument/publishDiagnostics', params: {
                uri, diagnostics: [{range, severity: 1, message: 'Python 測試診斷'}]
            }})
            break
        }
        default:
            if (message.id === 800) fs.writeFileSync('answer.json', JSON.stringify(message))
    }
}

// 只接受測試客戶端的小型封包，完整收到內容後才交付。
function readOne() {
    const index = pending.indexOf('\r\n\r\n')
    if (index < 0) return false
    const match = /Content-Length: (\d+)/i.exec(pending.subarray(0, index).toString())
    const size = Number(match[1])
    if (size > 1048576) throw new Error('封包過大')
    const end = index + 4 + size
    if (pending.length < end) return false
    const packet = pending.subarray(index + 4, end)
    pending = pending.subarray(end)
    receive(JSON.parse(packet.toString('utf8')))
    return true
}

process.stdin.on('data', chunk => {
    pending = Buffer.concat([pending, chunk])
    while (readOne()) {}
})
