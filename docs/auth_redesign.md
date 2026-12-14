# Acceso y navegación

La aplicación utiliza el tema institucional global en login,
registro y recuperación. No existe un tema oscuro local que reemplace la
preferencia general. Los tokens están documentados en [theme_palette.md](theme_palette.md).

Al arrancar se muestra la [splash de 2.7 segundos](splash_screen.md) en paralelo
con la restauración de sesión. Sin sesión se abre el login; con sesión
válida, HomeShell. Si la restauración tarda más, se espera en la splash.

AuthFlow conserva su Navigator con login (`/`, la primera pantalla), registro
(`/register`), confirmación de correo (`/confirm-email`) y recuperación
(`/forgot-password`). Registro y recuperación se apilan sobre el login y
vuelven a él («Inicia sesión», «Volver a iniciar sesión» o Atrás), sin acumular
pantallas. Al autenticar se desmonta toda la pila de acceso. Logout abre un
login nuevo, sin reproducir la splash. Cambiar de tema conserva la ruta y los campos.

La animación de objetos escolares fue eliminada por petición del usuario:
widget ParticleGlobe y respaldo, selectores, créditos, archivos Rive original
y adaptado, herramienta de adaptación y dependencias rive/rive_native. La animación
del circuito de la splash se conserva y utiliza solo Flutter.

El acceso es solo con correo y contraseña. Se eliminó el inicio con Google
(botón deshabilitado, `GoogleAuthService`, dependencia `google_sign_in` y
`GOOGLE_SERVER_CLIENT_ID`) porque el proyecto no usa Google Cloud. Con un solo
método ya no hace falta una pantalla de bienvenida que elija entre ellos: se
eliminó y el login muestra la marca. Registro, validación y recuperación
conservan su lógica y servicios.
Los formularios permiten desplazarse con teclado y texto ampliado.
