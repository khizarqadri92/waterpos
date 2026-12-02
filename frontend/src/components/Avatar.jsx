// A person's photo, or their initials when there is none
export const initials = (name = "") => name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join("").toUpperCase();
export const photoUrl = (key) => (key ? `/api/v1/public/avatars/${key}` : null);

export default function Avatar({ name, photoKey, size = 36, className = "" }) {
  const style = { width: size, height: size, fontSize: Math.round(size * 0.38) };
  return photoKey
    ? <img className={`avatar avatar--photo ${className}`} src={photoUrl(photoKey)} alt="" style={style} />
    : <span className={`avatar ${className}`} style={style} aria-hidden="true">{initials(name)}</span>;
}

// Square-crop and shrink a photo in the browser (256 px JPEG, small upload)
export function squarePhoto(file, size = 256) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      const side = Math.min(img.width, img.height);
      const c = document.createElement("canvas");
      c.width = size; c.height = size;
      const g = c.getContext("2d");
      g.fillStyle = "#FFFFFF";
      g.fillRect(0, 0, size, size);
      g.drawImage(img, (img.width - side) / 2, (img.height - side) / 2, side, side, 0, 0, size, size);
      URL.revokeObjectURL(img.src);
      resolve(c.toDataURL("image/jpeg", 0.88));
    };
    img.onerror = () => reject(new Error("This file is not a picture we can read"));
    img.src = URL.createObjectURL(file);
  });
}
