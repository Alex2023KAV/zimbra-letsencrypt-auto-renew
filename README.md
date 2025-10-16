# 🔐 Zimbra Let's Encrypt Auto-Renewal Script

Automatic SSL certificate renewal and deployment script for Zimbra Mail Server with Telegram notifications.

[🇷🇺 Russian README](#russian-readme) | [🇬🇧 English README](#english-readme)

---

## 🇬🇧 English Version

### ✨ Features

- ✅ **Automatic SSL certificate renewal** using Let's Encrypt (certbot)
- ✅ **Automatic deployment** to all Zimbra services (IMAP, MTA, Proxy, LDAP)
- ✅ **Telegram notifications** on success or failure
- ✅ **Smart certificate chain handling** (auto-fixes missing root CA)
- ✅ **Graceful service reload** (no connection drops)
- ✅ **Comprehensive error handling** at every step

### 📋 Requirements

- Zimbra Mail Server (tested on 8.8.x, 9.x, 10.x)
- Certbot (snap or apt installation)
- Root access
- Ubuntu/Debian or similar

### 🚀 Quick Installation
```bash
# Download script
wget https://raw.githubusercontent.com/YOUR_USERNAME/zimbra-letsencrypt-auto-renew/main/zimbra_le_autorenew.sh -O /usr/local/sbin/zimbra_le_autorenew.sh
chmod +x /usr/local/sbin/zimbra_le_autorenew.sh

# Create config
mkdir -p /etc/zimbra_ssl
wget https://raw.githubusercontent.com/YOUR_USERNAME/zimbra-letsencrypt-auto-renew/main/config.env.example -O /etc/zimbra_ssl/config.env
nano /etc/zimbra_ssl/config.env
chmod 600 /etc/zimbra_ssl/config.env

# Add to cron
crontab -e
# Add: 0 3 * * * /usr/local/sbin/zimbra_le_autorenew.sh renew >> /var/log/zimbra_ssl_cron.log 2>&1
```

### 📖 Usage
```bash
# Deploy certificate
/usr/local/sbin/zimbra_le_autorenew.sh deploy

# Run renewal check
/usr/local/sbin/zimbra_le_autorenew.sh renew
```

---

## 🇷🇺 Русская версия

### ✨ Возможности

- ✅ **Автоматическое обновление SSL** через Let's Encrypt
- ✅ **Автоматическая установка** во все сервисы Zimbra
- ✅ **Уведомления в Telegram**
- ✅ **Умная обработка цепочки сертификатов**
- ✅ **Мягкая перезагрузка сервисов**

### 🚀 Установка
```bash
# Скачайте скрипт
wget https://raw.githubusercontent.com/YOUR_USERNAME/zimbra-letsencrypt-auto-renew/main/zimbra_le_autorenew.sh -O /usr/local/sbin/zimbra_le_autorenew.sh
chmod +x /usr/local/sbin/zimbra_le_autorenew.sh

# Создайте конфиг
mkdir -p /etc/zimbra_ssl
nano /etc/zimbra_ssl/config.env
chmod 600 /etc/zimbra_ssl/config.env

# Добавьте в cron
crontab -e
# Добавьте: 0 3 * * * /usr/local/sbin/zimbra_le_autorenew.sh renew >> /var/log/zimbra_ssl_cron.log 2>&1
```

### 📝 Лицензия

MIT License

### ⭐ Поддержка

Если скрипт помог - поставьте звёздочку! ⭐
