// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct AssistStrings {
    let tool: String
    let detail: String
    let indent: String
    let input: String
    let preview: String
    let sample: String
    let failed: String

    init(_ language: AppLanguage) {
        (tool, detail, indent, input, preview, sample, failed) = Self.labels(language)
    }

    private static func labels(_ language: AppLanguage) -> (String, String, String, String, String, String, String) {
        switch language {
        case .enUS:
            return ("Clean up spacing", "Remove extra spaces and tabs on this Mac. Line breaks stay intact.",
                    "Keep indentation", "Type or paste text", "Preview", "Try an example", "Copy failed")
        case .nl:
            return ("Spaties opschonen", "Verwijder extra spaties en tabs lokaal. Regeleinden blijven behouden.",
                    "Inspringing behouden", "Typ of plak tekst", "Voorbeeld", "Probeer een voorbeeld", "Kopiëren mislukt")
        case .ptBR:
            return ("Limpar espaços", "Remova espaços e tabulações extras no Mac sem alterar as quebras de linha.",
                    "Manter recuo", "Digite ou cole texto", "Prévia", "Testar exemplo", "Falha ao copiar")
        case .tr:
            return ("Boşlukları düzenle", "Fazla boşlukları ve sekmeleri Mac’te kaldırır. Satır sonları korunur.",
                    "Girintiyi koru", "Metin yazın veya yapıştırın", "Önizleme", "Örnek dene", "Kopyalanamadı")
        case .ru:
            return ("Убрать лишние пробелы", "Убирает лишние пробелы и табуляцию на Mac, сохраняя переносы строк.",
                    "Сохранять отступы", "Введите или вставьте текст", "Просмотр", "Попробовать пример", "Ошибка копирования")
        case .es:
            return ("Limpiar espacios", "Elimina espacios y tabulaciones extra en el Mac sin cambiar los saltos de línea.",
                    "Conservar sangría", "Escribe o pega texto", "Vista previa", "Probar ejemplo", "Error al copiar")
        case .sk:
            return ("Upraviť medzery", "Odstráni nadbytočné medzery a tabulátory na Macu. Zachová zlomy riadkov.",
                    "Zachovať odsadenie", "Napíšte alebo vložte text", "Náhľad", "Skúsiť príklad", "Kopírovanie zlyhalo")
        case .cs:
            return ("Upravit mezery", "Odstraní nadbytečné mezery a tabulátory na Macu. Zachová konce řádků.",
                    "Zachovat odsazení", "Napište nebo vložte text", "Náhled", "Zkusit příklad", "Kopírování selhalo")
        case .de:
            return ("Abstände bereinigen", "Entfernt überzählige Leerzeichen und Tabulatoren lokal. Zeilenumbrüche bleiben erhalten.",
                    "Einzüge beibehalten", "Text eingeben oder einsetzen", "Vorschau", "Beispiel testen", "Kopieren fehlgeschlagen")
        case .fr:
            return ("Nettoyer les espaces", "Supprime les espaces et tabulations en trop sur ce Mac en gardant les sauts de ligne.",
                    "Conserver les retraits", "Saisir ou coller du texte", "Aperçu", "Essayer un exemple", "Échec de la copie")
        case .it:
            return ("Sistema spazi", "Rimuove spazi e tabulazioni in più sul Mac, mantenendo le interruzioni di riga.",
                    "Mantieni rientri", "Scrivi o incolla testo", "Anteprima", "Prova un esempio", "Copia non riuscita")
        case .ja:
            return ("空白を整理", "このMacで余分なスペースとタブを削除し、改行を保持します。",
                    "インデントを保持", "テキストを入力またはペースト", "プレビュー", "例を試す", "コピーできませんでした")
        case .ko:
            return ("공백 정리", "Mac에서 불필요한 공백과 탭을 제거하고 줄바꿈을 유지합니다.",
                    "들여쓰기 유지", "텍스트 입력 또는 붙여넣기", "미리보기", "예제 사용", "복사 실패")
        case .uk:
            return ("Прибрати зайві пробіли", "Видаляє зайві пробіли й табуляцію на Mac, зберігаючи переноси рядків.",
                    "Зберігати відступи", "Введіть або вставте текст", "Перегляд", "Спробувати приклад", "Не вдалося скопіювати")
        case .zhHans:
            return ("清理空格", "在本机移除多余的空格和制表符，保留换行。",
                    "保留缩进", "键入或粘贴文本", "预览", "试用示例", "复制失败")
        case .zhTW, .zhHK:
            return ("清理空格", "在本機移除多餘的空格和定位字元，保留換行。",
                    "保留縮排", "輸入或貼上文字", "預覽", "試用範例", "複製失敗")
        case .ca:
            return ("Neteja els espais", "Elimina espais i tabulacions sobrants al Mac sense canviar els salts de línia.",
                    "Conserva el sagnat", "Escriu o enganxa text", "Previsualització", "Prova un exemple", "No s’ha pogut copiar")
        }
    }
}
