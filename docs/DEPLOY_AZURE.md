# העלאת FinGuide לפרודקשן ב-Microsoft Azure

המדריך מעלה את FinGuide כקונטיינר אחד ל-**Azure App Service (Linux)**:

```
דפדפן ──HTTPS──► App Service (קונטיינר: Express + ה-frontend הבנוי + tesseract/poppler)
                     │                         │
                     ▼                         ▼
             MongoDB Atlas (M0)        Azure Files  ←  backend/uploads (תלושים שהועלו)
```

- **Image:** `Dockerfile` בשורש הריפו. הוא בונה את ה-frontend ומגיש אותו מ-Express באותו origin, ולכן אין צורך ב-CORS או ב-`VITE_API_URL`. ה-`backend/Dockerfile` נשאר לפיתוח בלבד.
- **קבצים:** התלושים נשמרים ב-`backend/uploads`. הדיסק של הקונטיינר נמחק בכל הפעלה מחדש, ולכן התיקייה מחוברת ל-Azure Files.
- **מסד נתונים:** MongoDB Atlas, שכבה חינמית.
- **עלות משוערת:** App Service B1 בערך 13$ לחודש, ACR Basic בערך 5$ לחודש, Storage סנטים בודדים, Atlas M0 חינם.

כל הפקודות כתובות ל-PowerShell ורצות משורש הריפו.

---

## 0. התקנה והתחברות

```powershell
winget install -e --id Microsoft.AzureCLI
```

פותחים חלון PowerShell חדש, ואז:

```powershell
az login
az account list -o table
az account set --subscription "<שם או ID של ה-subscription>"
```

הפרויקט האחר שלך לא מושפע: הכל נוצר ב-Resource Group נפרד. כדי למחוק את הכל בסוף מריצים `az group delete -n $RG`.

## 1. משתנים

```powershell
$RG       = "finguide-prod-rg"
$LOC      = "israelcentral"          # אם האזור חסום ב-subscription: westeurope
$ACR      = "finguideacr$(Get-Random -Max 99999)"   # שם ייחודי גלובלית, אותיות קטנות ומספרים בלבד
$ST       = "finguidest$(Get-Random -Max 99999)"    # שם ייחודי גלובלית
$PLAN     = "finguide-plan"
$APP      = "finguide-$(Get-Random -Max 99999)"     # יהפוך ל-https://$APP.azurewebsites.net
$GOOGLE_CLIENT_ID = "<Web Client ID מ-Google Cloud Console>"
$APP_URL  = "https://$APP.azurewebsites.net"
```

שמור את הערכים שנוצרו (`echo $ACR $ST $APP`). תצטרך אותם לעדכונים בעתיד.

## 2. MongoDB Atlas

1. ב-https://cloud.mongodb.com יוצרים Cluster מסוג **M0 (Free)**, עם Provider **Azure** ואזור קרוב (Israel Central או West Europe).
2. ב-**Database Access** יוצרים משתמש עם סיסמה חזקה.
3. ב-**Network Access** מוסיפים `0.0.0.0/0`. ל-App Service אין IP יוצא קבוע בתוכנית B1, ולכן ההגנה היא הסיסמה החזקה.
4. ב-**Connect → Drivers** מעתיקים את ה-URI ומוסיפים את שם מסד הנתונים לפני ה-`?`:
   `mongodb+srv://USER:PASS@cluster0.xxxx.mongodb.net/finguide?retryWrites=true&w=majority`

```powershell
$MONGODB_URI = "<ה-URI המלא>"
```

## 3. Resource Group ו-Container Registry

```powershell
az group create -n $RG -l $LOC
az acr create -n $ACR -g $RG --sku Basic --admin-enabled true
```

## 4. בניית ה-image

**אפשרות א': בנייה בענן**, בלי Docker מקומי:

```powershell
az acr build -r $ACR -t finguide:v1 --build-arg VITE_GOOGLE_CLIENT_ID=$GOOGLE_CLIENT_ID .
```

אם מתקבלת שגיאה ש-ACR Tasks לא זמין ב-subscription (קורה במנויי Free/Student), משתמשים באפשרות ב'.

**אפשרות ב': בנייה מקומית** (Docker Desktop צריך לרוץ):

```powershell
docker build --build-arg VITE_GOOGLE_CLIENT_ID=$GOOGLE_CLIENT_ID -t "$ACR.azurecr.io/finguide:v1" .
az acr login -n $ACR
docker push "$ACR.azurecr.io/finguide:v1"
```

ה-`.dockerignore` בשורש מוציא מה-build את `.env` ואת `uploads/`, כך שסודות ותלושים אמיתיים לא נכנסים ל-image.

## 5. אחסון קבוע לקבצים (Azure Files)

```powershell
az storage account create -n $ST -g $RG -l $LOC --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --allow-blob-public-access false
az storage share-rm create --storage-account $ST -g $RG --name uploads --quota 5
$ST_KEY = az storage account keys list -n $ST -g $RG --query "[0].value" -o tsv
```

## 6. App Service

```powershell
az appservice plan create -n $PLAN -g $RG -l $LOC --is-linux --sku B1

$ACR_PASS = az acr credential show -n $ACR --query "passwords[0].value" -o tsv
az webapp create -g $RG -p $PLAN -n $APP `
  --container-image-name "$ACR.azurecr.io/finguide:v1" `
  --container-registry-url "https://$ACR.azurecr.io" `
  --container-registry-user $ACR `
  --container-registry-password $ACR_PASS

az webapp config storage-account add -g $RG -n $APP `
  --custom-id uploads --storage-type AzureFiles `
  --account-name $ST --share-name uploads --access-key $ST_KEY `
  --mount-path /usr/src/app/backend/uploads

# Always On שומר את ה-cron jobs פעילים. HTTPS בלבד.
az webapp config set -g $RG -n $APP --always-on true
az webapp update -g $RG -n $APP --https-only true
az webapp log config -g $RG -n $APP --docker-container-logging filesystem
```

## 7. משתני סביבה (סודות)

ב-Windows, פקודת `az` שוברת ערכים שמכילים `&`, וה-URI של Atlas מכיל `&`. לכן ההגדרות נשלחות מקובץ JSON זמני שנמחק מיד אחר כך. זה גם משאיר את הסודות מחוץ להיסטוריית הפקודות.

```powershell
$bytes = New-Object byte[] 48
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$JWT_SECRET = [Convert]::ToBase64String($bytes)

$settings = [ordered]@{
  WEBSITES_PORT              = "8080"
  NODE_ENV                   = "production"
  MONGODB_URI                = $MONGODB_URI
  JWT_SECRET                 = $JWT_SECRET
  JWT_EXPIRE                 = "7d"
  CLIENT_URL                 = $APP_URL
  APP_PUBLIC_URL             = $APP_URL
  GOOGLE_CLIENT_ID           = $GOOGLE_CLIENT_ID
  MAX_UPLOAD_SIZE_MB         = "10"
  PAYSLIP_EXTRACTION_MODE    = "legacy"
  PAYSLIP_VISION_IDENTITY_FALLBACK = "false"
}
$tmp = Join-Path $env:TEMP "finguide-appsettings.json"
$settings.GetEnumerator() | ForEach-Object { @{ name = $_.Key; value = $_.Value; slotSetting = $false } } |
  ConvertTo-Json | Out-File -Encoding utf8 $tmp
az webapp config appsettings set -g $RG -n $APP --settings "@$tmp" -o none
Remove-Item $tmp
```

הגדרות אופציונליות מוסיפים באותה דרך. את הרשימה המלאה אפשר לראות ב-`backend/.env.example`:

| תכונה | משתנים |
|---|---|
| איפוס סיסמה במייל | `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM` |
| ייבוא תלושים מ-Gmail | `GOOGLE_CLIENT_SECRET`, `GOOGLE_TOKEN_ENCRYPTION_KEY` |
| עוזר AI (LLM) | `OLLAMA_URL`, `OLLAMA_MODEL`. דורש שרת Ollama נפרד. בלעדיו, תשובות מבוססות-כללים עדיין עובדות |
| FinQ / נתוני ממשלה | `FINQ_*`, `PENSIANET_*`, `GOV_*` וכו' |

## 8. Google OAuth

ב-Google Cloud Console → **APIs & Services → Credentials** → ה-Web Client ID:

- **Authorized JavaScript origins:** מוסיפים `https://<APP>.azurewebsites.net`
- **Authorized redirect URIs** (רק אם משתמשים בייבוא מ-Gmail): מוסיפים `https://<APP>.azurewebsites.net/integrations/email`

## 9. בדיקה

```powershell
az webapp restart -g $RG -n $APP
curl.exe "$APP_URL/api/health"
start $APP_URL
```

1. נרשמים ומתחברים, גם עם סיסמה וגם עם Google.
2. מעלים תלוש PDF ומוודאים שהוא מעובד (`completed`).
3. מריצים `az webapp restart -g $RG -n $APP` ומוודאים שהתלוש עדיין נפתח. זה מאשר שה-Azure Files מחובר נכון.

לוגים בזמן אמת:

```powershell
az webapp log tail -g $RG -n $APP
```

## 10. עדכון גרסה

```powershell
git pull
az acr build -r $ACR -t finguide:v2 --build-arg VITE_GOOGLE_CLIENT_ID=$GOOGLE_CLIENT_ID .
az webapp config container set -g $RG -n $APP --container-image-name "$ACR.azurecr.io/finguide:v2"
```

לחזרה לגרסה קודמת מריצים את אותה פקודה עם `:v1`.

## מגבלות ידועות

- **זמן בקשה:** App Service מנתק בקשות אחרי 230 שניות. העלאת תלוש רצה באופן סינכרוני, כולל OCR. תלוש סרוק רגיל מסתיים הרבה לפני כן.
- **מופע אחד:** כרגע צריך להשאיר מופע אחד. ה-rate limiter נשמר בזיכרון, וה-cron jobs ירוצו פעמיים אם יהיו שני מופעים.
- **root:** הקונטיינר רץ כ-root, כי mount של Azure Files (SMB) שייך ל-root.
- **דומיין מותאם:** `az webapp config hostname add` ואחריו `az webapp config ssl create`, ואז מעדכנים את `CLIENT_URL`, `APP_PUBLIC_URL` ואת Google OAuth.
