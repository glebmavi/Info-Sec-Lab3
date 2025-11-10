import pandas as pd
import matplotlib.pyplot as plt
import seaborn as sns

# Загрузка данных
df = pd.read_csv("FarBenchmark_Results.csv")

# Преобразование типов данных
df["FileSize"] = df["FileSize"].str.replace(" GB", "").astype(float)
df["CopyTime"] = pd.to_numeric(df["CopyTime"])

print("=== ОСНОВНАЯ ИНФОРМАЦИЯ О ДАННЫХ ===")
print(f"Всего записей: {len(df)}")
print(f"Размеры файлов: {df['FileSize'].unique()} GB")
print(f"Приоритеты: {df['Priority'].unique()}")
print(f"Итерации: {df['Iteration'].unique()}")
print(f"Использование системного копирования: {df['UseSystemCopy'].unique()}")

print("\n=== СТАТИСТИКА ПО ВРЕМЕНИ КОПИРОВАНИЯ ===")
print(f"Общее среднее время: {df['CopyTime'].mean():.2f} сек")
print(f"Минимальное время: {df['CopyTime'].min():.2f} сек")
print(f"Максимальное время: {df['CopyTime'].max():.2f} сек")

# Анализ по группам
print("\n=== АНАЛИЗ ПО РАЗМЕРАМ ФАЙЛОВ ===")
for size in sorted(df["FileSize"].unique()):
    size_data = df[df["FileSize"] == size]
    print(f"Размер {size} GB: {size_data['CopyTime'].mean():.2f} сек (стандартное отклонение: {size_data['CopyTime'].std():.2f})")

print("\n=== АНАЛИЗ ПО ПРИОРИТЕТАМ ===")
for priority in df["Priority"].unique():
    priority_data = df[df["Priority"] == priority]
    print(f"Приоритет {priority}: {priority_data['CopyTime'].mean():.2f} сек")

print("\n=== АНАЛИЗ ПО СИСТЕМНОМУ КОПИРОВАНИЮ ===")
system_copy_stats = df.groupby("UseSystemCopy")["CopyTime"].agg(["mean", "std"])
print(f"Системное копирование ВКЛ: {system_copy_stats.loc[True, 'mean']:.2f} сек")
print(f"Системное копирование ВЫКЛ: {system_copy_stats.loc[False, 'mean']:.2f} сек")

# Создание матриц для каждого размера файла
fig, axes = plt.subplots(1, 3, figsize=(18, 6))
fig.suptitle('Время копирования (секунды) по приоритетам и системному копированию', fontsize=16)

file_sizes = sorted(df["FileSize"].unique())
priorities = df["Priority"].unique()
system_copy = df["UseSystemCopy"].unique()

for i, size in enumerate(file_sizes):
    pivot_data = df[df["FileSize"] == size].pivot_table(
        values="CopyTime",
        index="UseSystemCopy",
        columns="Priority",
        aggfunc="mean"
    ).reindex(columns=priorities, index=system_copy)
    
    sns.heatmap(pivot_data, 
                annot=True, 
                fmt=".2f", 
                cmap="YlOrRd", 
                cbar_kws={'label': 'Время (секунды)'},
                ax=axes[i])
    
    axes[i].set_title(f'Размер файла: {size} GB')
    axes[i].set_xlabel('Приоритет')
    axes[i].set_ylabel('Системное копирование')
    axes[i].set_yticklabels(['ВЫКЛ', 'ВКЛ'])

plt.tight_layout()
plt.savefig('far_benchmark_analysis.png', dpi=300, bbox_inches='tight')